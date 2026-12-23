import Foundation

// Akilli medya tuslari (docs/protokol.md bolum 18.7): saf karar, zaman disaridan (saniye, tek yonlu saat).

/// NX_KEYTYPE_* kodlari.
public enum MedyaTus {
    public static let sesArti = 0, sesEksi = 1, sessiz = 7, oynat = 16
    public static let sonraki = 17, onceki = 18, ileri = 19, geri = 20

    /// Yonlendirilebilen tusun karsiya gidecek komutu; digerleri (parlaklik vb.) nil.
    public static func komut(_ kod: Int) -> MedyaKomut? {
        switch kod {
        case sesArti: .sesArti
        case sesEksi: .sesEksi
        case sessiz: .sessiz
        case oynat: .degistir
        case sonraki, ileri: .sonraki
        case onceki, geri: .onceki
        default: nil
        }
    }
}

public struct MedyaTusOlayi: Equatable, Sendable {
    public var kod: Int
    public var basildi: Bool
    public var tekrar: Bool

    public init(kod: Int, basildi: Bool, tekrar: Bool = false) {
        self.kod = kod; self.basildi = basildi; self.tekrar = tekrar
    }

    /// Sistem tanimli olay: alt tur 8; data1 = kod << 16 | durum (0xA basildi, 0xB birakildi) << 8 | tekrar.
    public static func coz(altTur: Int, data1: Int) -> MedyaTusOlayi? {
        guard altTur == 8 else { return nil }
        let durum = (data1 >> 8) & 0xFF
        guard durum == 0xA || durum == 0xB else { return nil }
        return MedyaTusOlayi(kod: (data1 >> 16) & 0xFFFF, basildi: durum == 0xA, tekrar: data1 & 1 == 1)
    }
}

public enum MedyaTusKarari: Equatable, Sendable {
    case gecir
    case yut
    case yutVeGonder(MedyaKomut)
}

public struct MedyaYonlendirici: Sendable {
    /// Karsi durdurduktan sonra oynat / ileri / geri hakki.
    public static let hakSn: TimeInterval = 60
    /// Bu sure haber yoksa karsi "calmiyor".
    public static let bayatSn: TimeInterval = 15
    /// Mac'in kendi urettigi olay icin ikinci koruma penceresi.
    public static let kendiSn: TimeInterval = 0.5

    private var yerel = false
    private var karsiCaliyor = false
    private var karsiAn: TimeInterval = 0
    private var sonCalma: TimeInterval?
    /// Basisi yutulan tuslar: birakmasi da yutulur.
    private var yutulan: Set<Int> = []
    private var beklenen: [(olay: MedyaTusOlayi, son: TimeInterval)] = []
    /// Isaretli olay yakalayiciya bir kez ulasti: ikinci koruma gereksiz (gercek tusu kendi olayi sanmasin).
    private var isaretGuvenilir = false

    public init() {}

    public mutating func yerelDurum(_ caliyor: Bool) {
        yerel = caliyor
        if caliyor { sonCalma = nil }
    }

    public mutating func karsiDurum(caliyor: Bool, simdi: TimeInterval) {
        if !yerel, caliyor || karsiCaliyorMu(simdi) { sonCalma = simdi }
        karsiCaliyor = caliyor
        karsiAn = simdi
    }

    /// `yutulan` korunur: basisi yutulan tusun birakmasi sisteme sizmasin.
    public mutating func oturumBitti() {
        karsiCaliyor = false
        sonCalma = nil
    }

    /// Mac'in kendi basacagi medya tusu (basma + birakma).
    public mutating func kendiOlayi(kod: Int, simdi: TimeInterval) {
        beklenen.removeAll { $0.son < simdi }   // yakalayici kurulu degilken birikmesin
        guard !isaretGuvenilir else { return }
        for basildi in [true, false] {
            beklenen.append((MedyaTusOlayi(kod: kod, basildi: basildi), simdi + Self.kendiSn))
        }
    }

    private func karsiCaliyorMu(_ simdi: TimeInterval) -> Bool { karsiCaliyor && simdi - karsiAn <= Self.bayatSn }

    /// Kural 1-3.
    public func karsiyaMi(kod: Int, simdi: TimeInterval) -> Bool {
        if yerel { return false }
        if karsiCaliyorMu(simdi) { return true }
        guard let s = sonCalma, simdi - s <= Self.hakSn else { return false }
        return kod != MedyaTus.sesArti && kod != MedyaTus.sesEksi && kod != MedyaTus.sessiz
    }

    /// `acik`: ayar acik ve izin var.
    public mutating func isle(_ o: MedyaTusOlayi, isaretli: Bool, option: Bool, acik: Bool, oturum: Bool,
                              simdi: TimeInterval) -> MedyaTusKarari {
        if isaretli {
            isaretGuvenilir = true
            beklenen.removeAll()
            return .gecir
        }
        beklenen.removeAll { $0.son < simdi }
        if let i = beklenen.firstIndex(where: { $0.olay.kod == o.kod && $0.olay.basildi == o.basildi }) {
            beklenen.remove(at: i)
            return .gecir
        }
        guard let komut = MedyaTus.komut(o.kod) else { return .gecir }
        if !o.basildi { return yutulan.remove(o.kod) != nil ? .yut : .gecir }
        if o.tekrar {
            // Basistaki karar surer; yalniz ses tusunun tekrari karsiya gider.
            guard yutulan.contains(o.kod) else { return .gecir }
            let ses = komut == .sesArti || komut == .sesEksi
            return ses && acik && oturum ? .yutVeGonder(komut) : .yut
        }
        yutulan.remove(o.kod)
        guard acik, oturum, !option, karsiyaMi(kod: o.kod, simdi: simdi) else { return .gecir }
        yutulan.insert(o.kod)
        return .yutVeGonder(komut)
    }
}

/// Kisa sistem sesleri sayilmasin: 1,5 sn kesintisiz cikistan sonra true, 2 sn sessizlikten sonra false.
public struct CalmaSuzgeci: Sendable {
    public static let baslamaSn: TimeInterval = 1.5
    public static let durmaSn: TimeInterval = 2

    public private(set) var caliyor = false
    private var degisimAni: TimeInterval?

    public init() {}

    @discardableResult
    public mutating func besle(_ ham: Bool, simdi: TimeInterval) -> Bool {
        guard ham != caliyor else { degisimAni = nil; return caliyor }
        let bas = degisimAni ?? simdi
        degisimAni = bas
        if simdi - bas >= (ham ? Self.baslamaSn : Self.durmaSn) {
            caliyor = ham
            degisimAni = nil
        }
        return caliyor
    }
}

/// Mac -> telefon `medya.durum`: degisince ve calarken 5 sn'de bir.
public struct MacMedyaBildirici: Sendable {
    public static let yinelemeSn: TimeInterval = 5

    private var son: MedyaDurum?
    private var sonAn: TimeInterval = 0

    public init() {}

    public mutating func yeni(caliyor: Bool, ses: Int?, sessiz: Bool?, zorla: Bool = false,
                              simdi: TimeInterval) -> MedyaDurum? {
        let d = MedyaDurum(caliyor: caliyor, ses: ses, sessiz: sessiz)
        guard zorla || d != son || (caliyor && simdi - sonAn >= Self.yinelemeSn) else { return nil }
        son = d
        sonAn = simdi
        return d
    }
}
