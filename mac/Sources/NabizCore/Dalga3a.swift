import Foundation
import CryptoKit
import CoreGraphics

// Kamera, tarama, kumanda (docs/protokol.md bolum 22). Mesajlar PeerMessage'da; burada tipler, kamera veri
// kanali anahtar/cercevesi, kumanda tus eslemesi ve hiz sinirlayici. Arayuz yalniz bunlari cagirir.

// MARK: 22.1 Kamera mesajlari

public enum KameraLens: String, Codable, Sendable, CaseIterable { case arka, on }

public enum KameraHata: String, Codable, Sendable { case izin_yok, mesgul, desteklenmiyor }

public struct KameraAc: Codable, Equatable, Sendable {
    public var lens: KameraLens
    public var boy: Int
    public var fps: Int
    public init(lens: KameraLens, boy: Int, fps: Int) {
        self.lens = lens; self.boy = boy; self.fps = fps
    }
    /// Uzak odada en cok 720p/30.
    public func uzakSinirli() -> KameraAc { KameraAc(lens: lens, boy: min(boy, 720), fps: min(fps, 30)) }
}

public struct KameraDurum: Codable, Equatable, Sendable {
    public var acik: Bool
    public var lens: KameraLens?
    public var boy: Int?
    public var fps: Int?
    public var hata: KameraHata?
    public var port: Int?
    public init(acik: Bool, lens: KameraLens? = nil, boy: Int? = nil, fps: Int? = nil, hata: KameraHata? = nil, port: Int? = nil) {
        self.acik = acik; self.lens = lens; self.boy = boy; self.fps = fps; self.hata = hata; self.port = port
    }

    private enum CodingKeys: String, CodingKey { case acik, lens, boy, fps, hata, port }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        acik = try c.decode(Bool.self, forKey: .acik)
        lens = try? c.decodeIfPresent(KameraLens.self, forKey: .lens)
        boy = try c.decodeIfPresent(Int.self, forKey: .boy)
        fps = try c.decodeIfPresent(Int.self, forKey: .fps)
        // Bilinmeyen hata kodu (ileri surum) olumcul degil: desteklenmiyor say.
        if c.contains(.hata) { hata = (try? c.decode(KameraHata.self, forKey: .hata)) ?? .desteklenmiyor }
        port = try c.decodeIfPresent(Int.self, forKey: .port)
    }
}

public struct KameraOdak: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = min(1, max(0, x)); self.y = min(1, max(0, y)) }
}

public struct KameraAyar: Codable, Equatable, Sendable {
    public var lens: KameraLens?
    public var zoom: Double?
    public var fener: Bool?
    public var odak: KameraOdak?
    public init(lens: KameraLens? = nil, zoom: Double? = nil, fener: Bool? = nil, odak: KameraOdak? = nil) {
        self.lens = lens; self.zoom = zoom.map { max(1, $0) }; self.fener = fener; self.odak = odak
    }
}

// MARK: 22.1 Kamera veri kanali

public struct KameraKeys: Sendable {
    /// okm[0..32): tel -> mac (video yonu).
    public let telToMac: SymmetricKey
    /// okm[32..64): mac -> tel.
    public let macToTel: SymmetricKey
}

public enum KameraCrypto {
    public static let info = Data("nabiz/kamera/v1".utf8)

    public static func salt(oturum: String) -> Data { Data(SHA256.hash(data: Data(oturum.utf8))) }

    public static func deriveKeys(sessionKeyMaterial: Data, oturum: String) throws -> KameraKeys {
        guard sessionKeyMaterial.count == 64 else { throw PeerCryptoError.gecersizAnahtar }
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: sessionKeyMaterial),
                                         salt: salt(oturum: oturum), info: info, outputByteCount: 64)
        let b = okm.withUnsafeBytes { Data($0) }
        return KameraKeys(telToMac: SymmetricKey(data: Data(b[0..<32])), macToTel: SymmetricKey(data: Data(b[32..<64])))
    }
}

/// Kamera baglantisina ozel yonlu sifreleyici (bolum 5 paket bicimi, sayac 1'den, tekrar reddi).
public struct KameraCipher: Sendable {
    private var inner: PeerCipher
    public init(role: PeerRole, keys: KameraKeys) {
        let k = PeerSessionKeys(macToPhone: keys.macToTel, phoneToMac: keys.telToMac, sas: "", transcriptHash: Data())
        inner = PeerCipher(role: role, keys: k)
    }
    public mutating func seal(_ plaintext: Data) throws -> Data { try inner.seal(plaintext) }
    public mutating func open(_ packet: Data) throws -> Data { try inner.open(packet) }
}

public enum KameraFrameError: Error, Equatable, Sendable { case bos, bilinmeyenTur(UInt8), kisaVideo, cokBuyuk(Int) }

public enum KameraFrame: Equatable, Sendable {
    case kontrol(Data)
    case video(ptsUs: UInt64, anahtarKare: Bool, au: Data)
}

public enum KameraFraming {
    public static let kontrolTuru: UInt8 = 0x01
    public static let videoTuru: UInt8 = 0x03
    /// tur(1) + pts(8) + bayrak(1).
    public static let videoBasligi = 10
    public static let maxAU = 1_048_000

    public static func encodeControl(_ json: Data) -> Data { Data([kontrolTuru]) + json }

    public static func encodeVideo(ptsUs: UInt64, anahtarKare: Bool, au: Data) throws -> Data {
        guard au.count <= maxAU else { throw KameraFrameError.cokBuyuk(au.count) }
        var out = Data(capacity: videoBasligi + au.count)
        out.append(videoTuru)
        withUnsafeBytes(of: ptsUs.bigEndian) { out.append(contentsOf: $0) }
        out.append(anahtarKare ? 1 : 0)
        out.append(au)
        return out
    }

    public static func decode(_ p: Data) throws -> KameraFrame {
        guard !p.isEmpty else { throw KameraFrameError.bos }
        let s = p.startIndex
        switch p[s] {
        case kontrolTuru: return .kontrol(Data(p[(s + 1)...]))
        case videoTuru:
            guard p.count >= videoBasligi else { throw KameraFrameError.kisaVideo }
            var pts: UInt64 = 0
            for i in 1..<9 { pts = (pts << 8) | UInt64(p[s + i]) }
            let body = p[(s + videoBasligi)...]
            guard body.count <= maxAU else { throw KameraFrameError.cokBuyuk(body.count) }
            return .video(ptsUs: pts, anahtarKare: (p[s + 9] & 1) == 1, au: body)
        default: throw KameraFrameError.bilinmeyenTur(p[s])
        }
    }

    /// Ilk duz JSON cerceve: `{"t":"kamera.baglan","oturum":"..."}`.
    public static func baglanJSON(oturum: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["t": "kamera.baglan", "oturum": oturum], options: [.sortedKeys])) ?? Data()
    }

    /// Duz JSON ilk cerceveden oturum kimligi (kamera.baglan degilse nil).
    public static func baglanOturum(_ data: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              o["t"] as? String == "kamera.baglan", let s = o["oturum"] as? String, !s.isEmpty, s.count <= 64 else { return nil }
        return s
    }
}

// MARK: 22.3 Kumanda mesajlari

public enum KumandaTus: String, Codable, Sendable, CaseIterable { case sol, sag, orta }

public struct KumandaTik: Codable, Equatable, Sendable {
    public var tus: KumandaTus
    public var cift: Bool?
    public var basili: Bool?
    public init(tus: KumandaTus, cift: Bool? = nil, basili: Bool? = nil) { self.tus = tus; self.cift = cift; self.basili = basili }
}

public struct KumandaKlavye: Codable, Equatable, Sendable {
    public var metin: String?
    /// Ham tus adi: bilinmeyen ad yok sayilir (ileri surum), bu yuzden metin olarak tutulur.
    public var tus: String?
    public var ek: [String]?
    public init(metin: String? = nil, tus: String? = nil, ek: [String]? = nil) { self.metin = metin; self.tus = tus; self.ek = ek }
}

/// Kumanda tus adi -> macOS sanal tus kodu (Carbon kVK_*) ve ek tus -> CGEventFlags ham degeri.
/// CoreGraphics'e bagimli olmamak icin ham degerler; arayuz katmani CGEventFlags(rawValue:) ile kullanir.
public enum KumandaEslem {
    public static let tuslar: [String: UInt16] = [
        "enter": 36, "esc": 53, "sil": 51, "tab": 48, "bosluk": 49,
        "sol": 123, "sag": 124, "asagi": 125, "yukari": 126,
    ]
    public static let ekler: [String: UInt64] = [
        "cmd": 0x0010_0000, "opt": 0x0008_0000, "ctrl": 0x0004_0000, "shift": 0x0002_0000,
    ]

    public static func tusKodu(_ ad: String) -> UInt16? { tuslar[ad] }

    /// Bilinmeyen ek adlari yok sayilir.
    public static func bayraklar(_ ek: [String]?) -> UInt64 {
        (ek ?? []).reduce(0) { $0 | (ekler[$1] ?? 0) }
    }

    /// Metin uzunluk siniri (tek mesajda); fazlasi kesilir.
    public static let enFazlaMetin = 512

    /// CGEventKeyboardSetUnicodeString tek olayda ~20 UTF-16 birimi tasir; metni parcalar.
    public static func metinParcalari(_ metin: String, parca: Int = 20) -> [[UInt16]] {
        let u = Array(String(metin.prefix(enFazlaMetin)).utf16)
        guard !u.isEmpty else { return [] }
        var out: [[UInt16]] = []
        var i = 0
        while i < u.count {
            var j = min(u.count, i + parca)
            // Vekil cifti bolme.
            if j < u.count, UTF16.isLeadSurrogate(u[j - 1]) { j -= 1 }
            if j <= i { j = min(u.count, i + 2) }
            out.append(Array(u[i..<j])); i = j
        }
        return out
    }
}

/// Kayan pencere hiz sinirlayici (saniyede en cok `limit`). Zaman disaridan verilir (test edilebilir).
public struct HizSinirlayici: Sendable {
    public let limit: Int
    public let pencere: TimeInterval
    private var zamanlar: [TimeInterval] = []

    public init(limit: Int, pencere: TimeInterval = 1) { self.limit = max(1, limit); self.pencere = pencere }

    public mutating func izinVer(simdi: TimeInterval) -> Bool {
        let esik = simdi - pencere
        if let ilk = zamanlar.firstIndex(where: { $0 > esik }) { zamanlar.removeFirst(ilk) } else { zamanlar.removeAll() }
        guard zamanlar.count < limit else { return false }
        zamanlar.append(simdi)
        return true
    }
}

public enum KumandaPolitika {
    /// Mac tarafi siniri (telefon 60/sn yollar).
    public static let macLimit = 120
    /// Tik ve klavye hic atilmaz; yalniz fare, kaydirma ve tiksiz mutlak tasima sinirlanir.
    /// Basma / birakma (`basili` durum degisimi) KumandaMotor'da ayrica korunur.
    public static func sinirlanir(_ m: PeerMessage) -> Bool {
        switch m {
        case .kumandaFare, .kumandaKaydir: true
        case .kumandaMutlak(let k): k.tik == nil
        default: false
        }
    }

    /// Telefondan gelen kumanda mesaji mi (PhoneModel yonlendirmesi bunu kullanir).
    public static func kumandaMesaji(_ m: PeerMessage) -> Bool {
        switch m {
        case .kumandaFare, .kumandaTik, .kumandaKaydir, .kumandaKlavye, .kumandaMutlak: true
        default: false
        }
    }
}

/// Kumanda karari (22.3, saf). Ayar kaydi yoksa (nil) KAPALI. Uzak (internet) oturumda ayrica
/// "uzaktan kumanda" ayari gerekir. Kullanici bu oturum icin kestiyse kapali. Mac kilitliyken olaylar yok sayilir.
public enum KumandaKarar: Equatable, Sendable {
    case izinli, kapali, uzakKapali, kesildi, kilitli

    public static func karar(ayar: Bool?, uzakAyar: Bool?, uzak: Bool, kesildi: Bool, kilitli: Bool) -> KumandaKarar {
        guard ayar ?? false else { return .kapali }
        if uzak && !(uzakAyar ?? false) { return .uzakKapali }
        if kesildi { return .kesildi }
        if kilitli { return .kilitli }
        return .izinli
    }

    /// Telefona `kumanda.durum` ile bildirilen izin (erisilebilirlik ayrica). Kilit gecicidir; telefon
    /// kilidi `mac.state` ile ogrenir, bu yuzden kilitliyken de izin "acik" bildirilir (olaylar yine yok sayilir).
    public var bildirilir: Bool { self == .izinli || self == .kilitli }
}

/// Uzaktan erisim gostergesi (22.3): telefon kumanda ediyor / ekrani goruyor / dosyalara erisiyor.
public enum UzakErisimTuru: String, CaseIterable, Sendable { case kumanda, ekran, dosya }

public enum UzakGostergePolitika {
    /// Son olaydan bu kadar sure sonra gosterge kalkar (sn).
    public static let kalkma: TimeInterval = 120
    /// Son olay bu kadar yeniyse "canli" (sn).
    public static let canli: TimeInterval = 10

    /// En son olayi `kalkma` suresi icinde olan turler, en yenisi once.
    public static func gorunur(_ sonOlay: [UzakErisimTuru: TimeInterval], simdi: TimeInterval) -> [UzakErisimTuru] {
        sonOlay.filter { simdi - $0.value < kalkma && simdi >= $0.value }
            .sorted { $0.value > $1.value }
            .map(\.key)
    }
}

// MARK: 22.3 Mutlak kumanda (dokunmatik, Mac ekrani uzerinde)

public enum KumandaMutlakTik: String, Codable, Sendable, CaseIterable { case sol, sag, cift }

/// `kumanda.mutlak`: `x`, `y` 0-1 (ana ekrana gore), `tik?`, `basili?`.
public struct KumandaMutlak: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var tik: KumandaMutlakTik?
    public var basili: Bool?
    public init(x: Double, y: Double, tik: KumandaMutlakTik? = nil, basili: Bool? = nil) {
        self.x = x; self.y = y; self.tik = tik; self.basili = basili
    }

    private enum CodingKeys: String, CodingKey { case x, y, tik, basili }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        // Bilinmeyen tik (ileri surum) olumcul degil: yalniz tasi.
        tik = try? c.decodeIfPresent(KumandaMutlakTik.self, forKey: .tik)
        basili = try c.decodeIfPresent(Bool.self, forKey: .basili)
    }
}

// MARK: 22.3 Kumanda motoru (saf; CGEvent gonderimi KumandaOrtam arkasinda)

public enum KumandaFareTuru: Equatable, Sendable { case tasi, asagi, yukari, surukle }

/// Sisteme gonderilecek tek olay. Uygulama katmani bunu CGEvent'e cevirip `.cghidEventTap`'e yollar.
public enum KumandaOlay: Equatable, Sendable {
    /// `nokta`: genel ekran koordinati (sol ust koken). `sayi`: tik sayisi (cift tik 2).
    case fare(KumandaFareTuru, tus: KumandaTus, nokta: CGPoint, sayi: Int = 1, dx: Double = 0, dy: Double = 0)
    /// Piksel; yon (dogal kaydirma) uygulanmis.
    case kaydir(dx: Int32, dy: Int32)
    /// Tek parca Unicode metin (asagi + yukari).
    case metin([UInt16])
    case tus(kod: UInt16, bayrak: UInt64)
}

/// Sistem baglantisi: izin, imlec, ekranlar, saat ve olay gonderimi. Testte sahtesi kullanilir.
@MainActor public protocol KumandaOrtam: AnyObject {
    var ayarAcik: Bool { get }
    func izinVar() -> Bool
    func imlec() -> CGPoint
    /// Tum etkin ekranlarin birlesimi (genel koordinat).
    func tumEkranlar() -> CGRect
    /// Ana ekran (CGDisplayBounds(CGMainDisplayID())).
    func anaEkran() -> CGRect
    func dogalKaydirma() -> Bool
    func simdi() -> TimeInterval
    func gonder(_ olay: KumandaOlay)
    /// Izin yokken kumanda geldi (uygulama izin politikasina gore bir kez istem gosterebilir).
    func izinGerekli()
}

public enum KumandaSonuc: Equatable, Sendable { case islendi, ayarKapali, izinYok, sinirlandi, yokSayildi }

@MainActor
public struct KumandaMotor {
    private var sinir = HizSinirlayici(limit: KumandaPolitika.macLimit)
    /// Basili tutulan dugme (surukleme).
    public private(set) var suruklenen: KumandaTus?

    public init() {}

    @discardableResult
    public mutating func isle(_ m: PeerMessage, ortam: KumandaOrtam) -> KumandaSonuc {
        guard KumandaPolitika.kumandaMesaji(m) else { return .yokSayildi }
        guard ortam.ayarAcik else { return .ayarKapali }
        guard ortam.izinVar() else { ortam.izinGerekli(); return .izinYok }
        if sinirlanir(m), !sinir.izinVer(simdi: ortam.simdi()) { return .sinirlandi }
        switch m {
        case .kumandaFare(let dx, let dy): return tasi(dx, dy, ortam)
        case .kumandaTik(let t): tikla(t, ortam); return .islendi
        case .kumandaKaydir(let dx, let dy): return kaydir(dx, dy, ortam)
        case .kumandaKlavye(let k): yaz(k, ortam); return .islendi
        case .kumandaMutlak(let k): return mutlak(k, ortam)
        default: return .yokSayildi
        }
    }

    /// Basili kalan dugmeyi birak (oturum koparsa takili kalmasin).
    public mutating func birak(ortam: KumandaOrtam) {
        guard let t = suruklenen else { return }
        suruklenen = nil
        ortam.gonder(.fare(.yukari, tus: t, nokta: ortam.imlec()))
    }

    /// Basma / birakma gecisi hic atilmaz; yalniz surukleme hareketi ve duz tasima sinirlanir.
    private func sinirlanir(_ m: PeerMessage) -> Bool {
        if case .kumandaMutlak(let k) = m, let b = k.basili { return b && suruklenen != nil }
        return KumandaPolitika.sinirlanir(m)
    }

    /// Noktayi dikdortgenin icine kirpar (son piksel dahil degil).
    public static func kirp(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: min(r.maxX - 1, max(r.minX, p.x)), y: min(r.maxY - 1, max(r.minY, p.y)))
    }

    /// 0-1 oranini ana ekran noktasina cevirir.
    public static func mutlakNokta(x: Double, y: Double, ekran r: CGRect) -> CGPoint {
        let fx = min(1, max(0, x)), fy = min(1, max(0, y))
        return kirp(CGPoint(x: r.minX + fx * r.width, y: r.minY + fy * r.height), r)
    }

    private func tasi(_ dx: Double, _ dy: Double, _ o: KumandaOrtam) -> KumandaSonuc {
        guard dx.isFinite, dy.isFinite else { return .yokSayildi }
        let r = o.tumEkranlar()
        guard !r.isNull, !r.isEmpty else { return .yokSayildi }
        let p = o.imlec()
        let yeni = Self.kirp(CGPoint(x: p.x + dx, y: p.y + dy), r)
        if let t = suruklenen {
            o.gonder(.fare(.surukle, tus: t, nokta: yeni, dx: dx, dy: dy))
        } else {
            o.gonder(.fare(.tasi, tus: .sol, nokta: yeni, dx: dx, dy: dy))
        }
        return .islendi
    }

    private mutating func tikla(_ t: KumandaTik, _ o: KumandaOrtam) {
        let p = o.imlec()
        if let b = t.basili {
            if b {
                suruklenen = t.tus
                o.gonder(.fare(.asagi, tus: t.tus, nokta: p))
            } else {
                if suruklenen == t.tus { suruklenen = nil }
                o.gonder(.fare(.yukari, tus: t.tus, nokta: p))
            }
            return
        }
        o.gonder(.fare(.asagi, tus: t.tus, nokta: p)); o.gonder(.fare(.yukari, tus: t.tus, nokta: p))
        if t.cift == true {
            o.gonder(.fare(.asagi, tus: t.tus, nokta: p, sayi: 2)); o.gonder(.fare(.yukari, tus: t.tus, nokta: p, sayi: 2))
        }
    }

    private func kaydir(_ dx: Double, _ dy: Double, _ o: KumandaOrtam) -> KumandaSonuc {
        guard dx.isFinite, dy.isFinite else { return .yokSayildi }
        // Telefon parmak hareketini yollar; dogal kaydirmada icerik parmagi izler.
        let s: Double = o.dogalKaydirma() ? 1 : -1
        o.gonder(.kaydir(dx: Int32(max(-2000, min(2000, dx * s))), dy: Int32(max(-2000, min(2000, dy * s)))))
        return .islendi
    }

    private func yaz(_ k: KumandaKlavye, _ o: KumandaOrtam) {
        if let m = k.metin, !m.isEmpty {
            for parca in KumandaEslem.metinParcalari(m) { o.gonder(.metin(parca)) }
        }
        if let ad = k.tus, let kod = KumandaEslem.tusKodu(ad) {
            o.gonder(.tus(kod: kod, bayrak: KumandaEslem.bayraklar(k.ek)))
        }
    }

    private mutating func mutlak(_ k: KumandaMutlak, _ o: KumandaOrtam) -> KumandaSonuc {
        guard k.x.isFinite, k.y.isFinite else { return .yokSayildi }
        let r = o.anaEkran()
        guard !r.isNull, !r.isEmpty else { return .yokSayildi }
        let p = Self.mutlakNokta(x: k.x, y: k.y, ekran: r)
        if let tik = k.tik {
            // Tik oncesi imlec noktaya gider (hover / menu icin).
            o.gonder(.fare(.tasi, tus: .sol, nokta: p))
            switch tik {
            case .sol: o.gonder(.fare(.asagi, tus: .sol, nokta: p)); o.gonder(.fare(.yukari, tus: .sol, nokta: p))
            case .sag: o.gonder(.fare(.asagi, tus: .sag, nokta: p)); o.gonder(.fare(.yukari, tus: .sag, nokta: p))
            case .cift:
                o.gonder(.fare(.asagi, tus: .sol, nokta: p)); o.gonder(.fare(.yukari, tus: .sol, nokta: p))
                o.gonder(.fare(.asagi, tus: .sol, nokta: p, sayi: 2)); o.gonder(.fare(.yukari, tus: .sol, nokta: p, sayi: 2))
            }
            return .islendi
        }
        switch k.basili {
        case true?:
            if let t = suruklenen {
                o.gonder(.fare(.surukle, tus: t, nokta: p))
            } else {
                o.gonder(.fare(.tasi, tus: .sol, nokta: p))
                suruklenen = .sol
                o.gonder(.fare(.asagi, tus: .sol, nokta: p))
            }
        case false?:
            if let t = suruklenen {
                o.gonder(.fare(.surukle, tus: t, nokta: p))
                suruklenen = nil
                o.gonder(.fare(.yukari, tus: t, nokta: p))
            } else {
                o.gonder(.fare(.tasi, tus: .sol, nokta: p))
            }
        case nil:
            if let t = suruklenen { o.gonder(.fare(.surukle, tus: t, nokta: p)) } else { o.gonder(.fare(.tasi, tus: .sol, nokta: p)) }
        }
        return .islendi
    }
}

// MARK: Izin politikasi (tum Mac izinleri: Erisilebilirlik, Ekran Kaydi, Tam Disk Erisimi, bildirim)

public enum IzinPolitikasi {
    /// Kendiliginden istem yalniz: izin YOK, kullanici ozelligi ACMIS ve bu izin daha once HIC sorulmamis.
    /// Verilmisse asla; reddedilmis / sorulmussa yalniz ayar satiri ("Izin gerekli · Ac").
    public static func kendiligindenIstem(verildi: Bool, ozellikAcik: Bool, dahaOnceSoruldu: Bool) -> Bool {
        !verildi && ozellikAcik && !dahaOnceSoruldu
    }
}

// MARK: H.264 Annex-B -> AVCC (kamera cozucu icin)

public enum H264AnnexB {
    /// Baslangic kodlarina (00 00 01 / 00 00 00 01) gore NAL birimleri (baslangic kodu olmadan).
    public static func nalBirimleri(_ d: Data) -> [Data] {
        let b = [UInt8](d)
        var starts: [(bas: Int, veri: Int)] = []
        var i = 0
        while i + 2 < b.count {
            if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 {
                let bas = (i > 0 && b[i - 1] == 0) ? i - 1 : i
                starts.append((bas, i + 3)); i += 3
            } else { i += 1 }
        }
        var out: [Data] = []
        for (k, s) in starts.enumerated() {
            let son = k + 1 < starts.count ? starts[k + 1].bas : b.count
            if son > s.veri { out.append(Data(b[s.veri..<son])) }
        }
        return out
    }

    public static func tur(_ nal: Data) -> UInt8 { nal.first.map { $0 & 0x1F } ?? 0 }

    /// SPS (7) / PPS (8) disindaki NAL'lari 4 bayt uzunluk onekli AVCC bicimine cevirir.
    public static func avcc(_ nals: [Data]) -> Data {
        var out = Data()
        for n in nals where tur(n) != 7 && tur(n) != 8 && tur(n) != 9 {
            withUnsafeBytes(of: UInt32(n.count).bigEndian) { out.append(contentsOf: $0) }
            out.append(n)
        }
        return out
    }
}
