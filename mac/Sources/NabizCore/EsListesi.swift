// Es (eslesmis cihaz) listesi: veri modeli ve pin tasima. Saf mantik + GizliDosya tabanli kucuk depo.
// Belirtim: docs/protokol.md bolum 26; coklu cihaz plani bolum 2 (5 kural). Asama A: `enFazla = 1`, davranis degismez.
import Foundation

/// Eski surumun tek pini (`paired.json`): `PairedPhone` ile ayni JSON alanlari. Ayna / geri donus kopyasi.
public struct EskiPin: Codable, Equatable, Sendable {
    public var key: Data
    public var name: String
    public var model: String?
    public init(key: Data, name: String, model: String? = nil) { self.key = key; self.name = name; self.model = model }
}

public struct EsKaydi: Codable, Equatable, Sendable {
    public var anahtar: Data
    public var cihazId: String?
    public var ad: String
    public var model: String?
    public var platform: String?
    public var ozellikler: [String]?
    /// epoch ms.
    public var eklendi: Int64
    public var sonGorulme: Int64?
    public var uzakAcik: Bool
    /// Es basina hassas izinler; anahtar yoksa KAPALI (CLAUDE.md kurali).
    public var izinler: [String: Bool]

    public init(anahtar: Data, cihazId: String? = nil, ad: String, model: String? = nil, platform: String? = nil,
                ozellikler: [String]? = nil, eklendi: Int64 = 0, sonGorulme: Int64? = nil, uzakAcik: Bool = false,
                izinler: [String: Bool] = [:]) {
        self.anahtar = anahtar; self.cihazId = cihazId; self.ad = ad; self.model = model; self.platform = platform
        self.ozellikler = ozellikler; self.eklendi = eklendi; self.sonGorulme = sonGorulme
        self.uzakAcik = uzakAcik; self.izinler = izinler
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        anahtar = try c.decode(Data.self, forKey: .anahtar)
        cihazId = try c.decodeIfPresent(String.self, forKey: .cihazId)
        ad = try c.decode(String.self, forKey: .ad)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        ozellikler = try c.decodeIfPresent([String].self, forKey: .ozellikler)
        eklendi = try c.decodeIfPresent(Int64.self, forKey: .eklendi) ?? 0
        sonGorulme = try c.decodeIfPresent(Int64.self, forKey: .sonGorulme)
        uzakAcik = try c.decodeIfPresent(Bool.self, forKey: .uzakAcik) ?? false
        izinler = try c.decodeIfPresent([String: Bool].self, forKey: .izinler) ?? [:]
    }

    public func izin(_ ad: String) -> Bool { izinler[ad] ?? false }
    public var eskiPin: EskiPin { EskiPin(key: anahtar, name: ad, model: model) }

    static func pindenUret(_ p: EskiPin, izinler: [String: Bool]) -> EsKaydi {
        EsKaydi(anahtar: p.key, ad: p.name, model: p.model, izinler: izinler)
    }
}

public enum EsEkleSonucu: Equatable, Sendable {
    case eklendi
    case guncellendi
    /// `enFazla == 1`: tek kayit yenisiyle degisti (eski davranis: yeni pin eskiyi ezer). Eski anahtar.
    case degistirildi(eski: Data)
    case dolu
}

public enum EsCihazIdSonucu: Equatable, Sendable {
    case sabitlendi
    case ayni
    /// Kayit zaten baska bir id'ye sabitli: yeni id yok sayilir.
    case yoksayildi
    /// Ayni id baska anahtarli bir kayitta var: sabitlenmez, eski kaydi kaldirma ONERILIR (otomatik silinmez).
    case eskiKayitOnerisi(eskiAnahtar: Data)
    case bilinmeyenEs
}

public struct EsListesi: Codable, Equatable, Sendable {
    public static let surumNo = 1
    /// Asama A: tek es. Asama B'de 8'e acilir.
    public static let enFazla = 1

    public var surum: Int
    public var nesil: Int
    /// `paired.json` aynasinin en son yazilan anahtari (kural 3: eski surumde silinen pini ayirt eder).
    public var aynaAnahtar: Data?
    public var birincil: Data?
    public var esler: [EsKaydi]

    public init(nesil: Int = 0, aynaAnahtar: Data? = nil, birincil: Data? = nil, esler: [EsKaydi] = []) {
        self.surum = Self.surumNo; self.nesil = nesil; self.aynaAnahtar = aynaAnahtar
        self.birincil = birincil; self.esler = esler
    }

    public func kayit(_ anahtar: Data) -> EsKaydi? { esler.first { $0.anahtar == anahtar } }
    public var birincilKayit: EsKaydi? { birincil.flatMap { kayit($0) } ?? esler.first }

    /// Surum, bos olmayan ve tekrarsiz anahtarlar, birincil listede.
    var tutarli: Bool {
        guard surum == Self.surumNo else { return false }
        let a = esler.map(\.anahtar)
        guard !a.contains(where: \.isEmpty), Set(a).count == a.count else { return false }
        if let b = birincil, !a.contains(b) { return false }
        return true
    }

    /// Eski surume yazilacak ayna: birincil esin pini; es kalmadiysa nil (dosya silinir).
    public var aynaPin: EskiPin? { birincilKayit?.eskiPin }

    mutating func birincilDuzelt() {
        if let b = birincil, kayit(b) != nil { return }
        birincil = esler.first?.anahtar
    }

    @discardableResult
    public mutating func ekle(_ k: EsKaydi, sinir: Int = EsListesi.enFazla) -> EsEkleSonucu {
        if let i = esler.firstIndex(where: { $0.anahtar == k.anahtar }) {
            // Ayni anahtar: kimlik alanlari tazelenir, izin / cihazId / eklendi korunur.
            var m = esler[i]
            m.ad = k.ad; m.model = k.model ?? m.model; m.platform = k.platform ?? m.platform
            m.ozellikler = k.ozellikler ?? m.ozellikler
            if m.cihazId == nil { m.cihazId = k.cihazId }   // yeni nil ise mevcut korunur; uzakAcik hep mevcuttan
            esler[i] = m; nesil += 1
            return .guncellendi
        }
        if esler.count < sinir {
            esler.append(k); birincilDuzelt(); nesil += 1
            return .eklendi
        }
        if sinir == 1, esler.count == 1, let eski = esler.first {
            esler = [k]; birincil = k.anahtar; nesil += 1
            return .degistirildi(eski: eski.anahtar)
        }
        return .dolu
    }

    /// Kural 4: kayit listeden duser; birincil ise siradaki birincil olur. Yedek ve ayna `EsDeposu.kaydet` ile birlikte yazilir.
    @discardableResult
    public mutating func unut(_ anahtar: Data) -> Bool {
        guard let i = esler.firstIndex(where: { $0.anahtar == anahtar }) else { return false }
        esler.remove(at: i)
        if birincil == anahtar { birincil = nil }
        birincilDuzelt()
        nesil += 1
        return true
    }

    /// Kural 5: `cihazId` ilk dogrulanmis `hello`da sabitlenir; sonradan degisirse ya da baska esin id'siyse yok sayilir.
    public mutating func cihazIdSabitle(anahtar: Data, cihazId: String) -> EsCihazIdSonucu {
        guard let i = esler.firstIndex(where: { $0.anahtar == anahtar }) else { return .bilinmeyenEs }
        guard !cihazId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .yoksayildi }
        let id = cihazId.lowercased()
        if let mevcut = esler[i].cihazId { return mevcut.lowercased() == id ? .ayni : .yoksayildi }
        if let baska = esler.first(where: { $0.anahtar != anahtar && $0.cihazId?.lowercased() == id }) {
            return .eskiKayitOnerisi(eskiAnahtar: baska.anahtar)
        }
        esler[i].cihazId = cihazId; nesil += 1
        return .sabitlendi
    }
}

// MARK: Yukleme (kural 1-3), saf

public enum EsKopya: Equatable, Sendable {
    case yok
    case gecerli(EsListesi)
    case bozuk
    /// Dosya var ama okunamadi (gecici IO / izin hatasi): bozuk SAYILMAZ, tasinmaz, uzerine yazilmaz.
    case okunamadi

    public static func oku(_ veri: Data?) -> EsKopya {
        guard let veri else { return .yok }
        guard let l = try? JSONDecoder().decode(EsListesi.self, from: veri), l.tutarli else { return .bozuk }
        return .gecerli(l)
    }
}

public enum EsPinKopyasi: Equatable, Sendable {
    case yok
    case gecerli(EskiPin)
    case bozuk

    public static func oku(_ veri: Data?) -> EsPinKopyasi {
        guard let veri else { return .yok }
        guard let p = try? JSONDecoder().decode(EskiPin.self, from: veri), !p.key.isEmpty else { return .bozuk }
        return .gecerli(p)
    }
}

public enum EsKaynak: Equatable, Sendable {
    case ana, yedek
    /// `esler` yoktu ya da kullanilamadi; eski pinden uretildi.
    case eskiPin
    /// Hicbir kopya yok, eski pin de yok: gercekten eslesme yok.
    case bos
    /// Kopyalar bozuk ve eski pin yok: SESSIZCE "eslesme yok" denmez, kullaniciya sorun gosterilir.
    case kurtarilamadi
}

public struct EsYuklemeSonucu: Equatable, Sendable {
    public var liste: EsListesi
    public var kaynak: EsKaynak
    /// Sonuc kopyalardan farkli: yeniden yazilmali (iyilestirme, tasima, eski surum uzlastirmasi).
    public var degisti: Bool
    public var bozukAna: Bool
    public var bozukYedek: Bool
    /// Bir kopya okunamadi: sonuc yalniz bellekte kullanilir, hicbir dosya yazilmaz / tasinmaz.
    public var okunamadi = false
}

extension EsListesi {
    /// 26.3 kapisi (saf): bilinmeyen anahtar yalniz eslesme ekrani acikken, yerel agdan ve liste dolu degilken kabul edilir.
    public func yeniEsKabulEdilir(ekranAcik: Bool, yerelAg: Bool, sinir: Int = EsListesi.enFazla) -> Bool {
        ekranAcik && yerelAg && esler.count < sinir
    }

    /// Kural 1-3. `sinir`: asama (A: 1). `varsayilanIzinler`: tasinan esin bugunku genel ayarlari.
    public static func uzlastir(ana: EsKopya, yedek: EsKopya, eskiPin: EsPinKopyasi,
                                varsayilanIzinler: [String: Bool] = [:], sinir: Int = enFazla) -> EsYuklemeSonucu {
        let bozukAna = ana == .bozuk, bozukYedek = yedek == .bozuk
        let okunamadi = ana == .okunamadi || yedek == .okunamadi
        func sonuc(_ l: EsListesi, _ k: EsKaynak, _ d: Bool) -> EsYuklemeSonucu {
            EsYuklemeSonucu(liste: l, kaynak: k, degisti: d && !okunamadi, bozukAna: bozukAna, bozukYedek: bozukYedek, okunamadi: okunamadi)
        }
        var secilen: EsListesi?
        var kaynak = EsKaynak.ana
        switch (ana, yedek) {
        case (.gecerli(let a), .gecerli(let y)):
            if y.nesil > a.nesil { secilen = y; kaynak = .yedek } else { secilen = a }
        case (.gecerli(let a), _): secilen = a
        case (_, .gecerli(let y)): secilen = y; kaynak = .yedek
        default: break
        }
        guard var l = secilen else {
            if case .gecerli(let p) = eskiPin {
                // Kural 1 (ya da kural 2'nin son dusus noktasi): eski pinden tek kayitli liste.
                var n = EsListesi(nesil: 1)
                n.esler = [EsKaydi.pindenUret(p, izinler: varsayilanIzinler)]
                n.birincil = p.key
                return sonuc(n, .eskiPin, true)
            }
            if bozukAna || bozukYedek || okunamadi || eskiPin == .bozuk { return sonuc(EsListesi(), .kurtarilamadi, false) }
            return sonuc(EsListesi(), .bos, false)
        }
        var degisti = (kaynak == .yedek || bozukAna || bozukYedek || ana != yedek) && !okunamadi
        // Kural 3 / 5: eski surumde pin degistiyse / silindiyse liste ona uyar. Bozuk pin dosyasi hicbir sey silmez.
        switch eskiPin {
        case .gecerli(let p):
            if l.kayit(p.key) == nil {
                // Liste sinirdan buyukse (B'den geri donus) kayitlar silinmez, yeni es eklenmez (.dolu).
                let r = l.ekle(EsKaydi.pindenUret(p, izinler: varsayilanIzinler), sinir: sinir)
                if r != .dolu { degisti = true }
            } else if l.birincil != p.key {
                // Eski pin birincil olmayan esi gosteriyor: o es birincil olur; listedeki (eski) birincil yerinden
                // edilmis sayilir ve duser (birincil unut'ta paired.json -> esler.json arasi cokme dirilmez).
                if let eski = l.birincil { l.unut(eski) }
                l.birincil = p.key; l.nesil += 1; degisti = true
            }
        case .yok:
            if let ayna = l.aynaAnahtar, l.kayit(ayna) != nil {
                l.unut(ayna); degisti = true   // kullanici eski surumde silmis
            }
        case .bozuk: break
        }
        if l.aynaAnahtar != l.birincilKayit?.anahtar, !okunamadi { degisti = true }
        return sonuc(l, kaynak, degisti)
    }
}

// MARK: Dosya deposu

/// `esler.json` + `esler.yedek.json` (0600, GizliDosya) ve eski surum aynasi `paired.json`.
public struct EsDeposu: Sendable {
    public let dizin: URL
    public init(dizin: URL) { self.dizin = dizin }

    public var anaURL: URL { dizin.appendingPathComponent("esler.json") }
    public var yedekURL: URL { dizin.appendingPathComponent("esler.yedek.json") }
    public var aynaURL: URL { dizin.appendingPathComponent("paired.json") }

    private func oku(_ url: URL) -> Data?? {
        guard FileManager.default.fileExists(atPath: url.path) else { return .some(nil) }
        guard let d = try? Data(contentsOf: url) else { return nil }   // var ama okunamiyor
        return .some(d)
    }
    private func kopya(_ url: URL) -> EsKopya { oku(url).map { EsKopya.oku($0) } ?? .okunamadi }

    /// Bozuk dosyayi `.bozuk` adiyla saklar (kural 2).
    private func bozuguSakla(_ url: URL) {
        let hedef = url.appendingPathExtension("bozuk")
        try? FileManager.default.removeItem(at: hedef)
        try? FileManager.default.moveItem(at: url, to: hedef)
    }

    /// Uc kopyayi okur, uzlastirir, gerekirse yeniden yazar. `kurtarilamadi` ise hicbir sey uzerine yazilmaz.
    @discardableResult
    public func yukle(varsayilanIzinler: [String: Bool] = [:], sinir: Int = EsListesi.enFazla) -> EsYuklemeSonucu {
        for u in [anaURL, yedekURL, aynaURL] { GizliDosya.izinleriDuzelt(dosya: u) }
        let pin: EsPinKopyasi = oku(aynaURL).map { EsPinKopyasi.oku($0) } ?? .bozuk
        var s = EsListesi.uzlastir(ana: kopya(anaURL), yedek: kopya(yedekURL), eskiPin: pin,
                                   varsayilanIzinler: varsayilanIzinler, sinir: sinir)
        // Kurtarilamadiysa hicbir dosya tasinmaz / yazilmaz (kullanici elle kurtarabilsin).
        guard s.kaynak != .kurtarilamadi, !s.okunamadi else { return s }
        if s.bozukAna { bozuguSakla(anaURL) }
        if s.bozukYedek { bozuguSakla(yedekURL) }
        if s.degisti { try? kaydet(&s.liste) }
        return s
    }

    /// Yazim sirasi (belgelenmis sozlesme): ONCE eski pin aynasi (`paired.json`: yeni birincil yazilir ya da es kalmadiysa
    /// silinir), SONRA `esler.json`, en son `esler.yedek.json`. Yarida kesilirse yukleme kural 3 ile uzlastirir:
    /// ayna silinmis ama liste eski ise es dusurulur (silinen pin dirilmez); ayna yeni ama liste eski ise yeni pin eklenir.
    /// Dar pencere: unut + yeni birincil ayna yazildi, liste yazilmadi -> silinen es listede kalabilir (kabul edilen sinir).
    public func kaydet(_ liste: inout EsListesi) throws {
        let yeniAyna = liste.aynaPin
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        if let a = yeniAyna { try GizliDosya.yaz(try e.encode(a), to: aynaURL) }
        else if FileManager.default.fileExists(atPath: aynaURL.path) {
            try FileManager.default.removeItem(at: aynaURL)   // basarisizsa liste yazilmaz
        }
        liste.aynaAnahtar = yeniAyna?.key
        let veri = try e.encode(liste)
        try GizliDosya.yaz(veri, to: anaURL)
        try GizliDosya.yaz(veri, to: yedekURL)
    }
}

