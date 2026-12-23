import Foundation
import CryptoKit

// Gunluk kolayliklar (docs/protokol.md bolum 18): ortak pano, link, telefonu bul, medya kontrolu.
// Hicbir pano/link/medya icerigi diske yazilmaz ve gunluge basilmaz.

// MARK: Ortak pano (18.1)

public struct PanoMesaj: Codable, Equatable, Sendable {
    public enum Tur: String, Codable, Sendable { case metin, resim }
    public var tur: Tur
    public var metin: String?
    /// base64 PNG.
    public var resim: String?
    /// epoch ms.
    public var ts: Int64

    public init(tur: Tur, metin: String? = nil, resim: String? = nil, ts: Int64) {
        self.tur = tur; self.metin = metin; self.resim = resim; self.ts = ts
    }

    public static let enFazlaMetin = 1_048_576
    public static let enFazlaResim = 700 * 1024

    public static func metin(_ s: String, ts: Int64) -> PanoMesaj? {
        s.utf8.count <= enFazlaMetin ? PanoMesaj(tur: .metin, metin: s, ts: ts) : nil
    }
    /// Ham PNG 700 KiB'i asarsa nil (gonderilmez).
    public static func resim(png: Data, ts: Int64) -> PanoMesaj? {
        png.count <= enFazlaResim ? PanoMesaj(tur: .resim, resim: png.base64EncodedString(), ts: ts) : nil
    }

    /// Gecerli yuk: turune uygun alan dolu ve boyut sinirlari icinde.
    public var gecerli: Bool {
        switch tur {
        case .metin: return metin.map { $0.utf8.count <= Self.enFazlaMetin } ?? false
        case .resim:
            guard let r = resim, let d = Data(base64Encoded: r) else { return false }
            return d.count <= Self.enFazlaResim
        }
    }

    /// Yazilan icerigin ozeti (geri-yansima denetimi).
    public var ozet: String? {
        switch tur {
        case .metin: return metin.map { PanoOzet.metinOzeti($0) }
        case .resim: return resim.flatMap { Data(base64Encoded: $0) }.map { PanoOzet.ozet($0) }
        }
    }
}

public enum PanoOzet {
    /// Metin ozeti: satir sonlari `\n`'e cevrilir (CRLF / CR); Mac ve Windows ayni icerigi ayni ozete indirger.
    public static func metinOzeti(_ s: String) -> String {
        let n = s.unicodeScalars.contains("\r") ? s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : s
        return ozet(Data(n.utf8))
    }
    public static func ozet(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }
}

public enum PanoFiltre {
    /// Parola yoneticisi / gecici icerik isaretleri: bunlardan biri varsa pano GONDERILMEZ.
    public static let yasakTurler: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "com.agilebits.onepassword",
    ]
    public static func gonderilebilir(turler: [String]) -> Bool {
        !turler.contains { yasakTurler.contains($0) }
    }
}

/// Geri-yansima: eslerden yazilan icerik, yerel yoklamada geri yollanmasin. Coklu es icin son `halka` kadar YAZILAN
/// ozet 60 sn tutulur (iki esten art arda pano gelirse ilkinin gec gelen degisim olayi "yeni kopya" sanilmaz).
/// Yalniz yerel kullanicinin kopyasi yayilir; esten gelen pano asla iletilmez (tek sicrama).
public struct PanoGeriYansima: Equatable, Sendable {
    public static let halka = 16
    public static let sure: TimeInterval = 60

    public private(set) var yazilanlar: [(ozet: String, an: TimeInterval)] = []
    public private(set) var sonYazilan: String?
    public private(set) var sonGonderilen: String?
    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.sonYazilan == b.sonYazilan && a.sonGonderilen == b.sonGonderilen
            && a.yazilanlar.map(\.ozet) == b.yazilanlar.map(\.ozet) && a.yazilanlar.map(\.an) == b.yazilanlar.map(\.an)
    }

    /// `simdi` verilmezse sure denetimi yapilmaz (eski cagri bicimi: yalniz halka siniri gecerli).
    public mutating func yazildi(ozet: String, simdi: TimeInterval? = nil) {
        sonYazilan = ozet
        yazilanlar.append((ozet, simdi ?? 0))
        if yazilanlar.count > Self.halka { yazilanlar.removeFirst(yazilanlar.count - Self.halka) }
    }

    private func yazilmis(_ ozet: String, _ simdi: TimeInterval?) -> Bool {
        // `simdi` yoksa eski (Asama A) davranis: yalniz SON yazilan ozet bastirilir.
        guard let simdi else { return ozet == sonYazilan }
        return yazilanlar.contains { $0.ozet == ozet && simdi - $0.an < Self.sure }
    }

    /// Gonderilmeli mi? Son 16 yazilandan biriyle (60 sn) ya da son gonderilenle ayniysa hayir; evetse kaydeder.
    public mutating func gonder(ozet: String, simdi: TimeInterval? = nil) -> Bool {
        if yazilmis(ozet, simdi) || ozet == sonGonderilen { return false }
        sonGonderilen = ozet
        return true
    }
}

// MARK: Link (18.2)

public enum LinkDogrula {
    public static let enFazlaUzunluk = 4096
    /// Yalniz http/https, ana makineli, <= 4096 karakter; aksi nil.
    public static func url(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= enFazlaUzunluk, let u = URL(string: t),
              let sch = u.scheme?.lowercased(), sch == "http" || sch == "https",
              let h = u.host, !h.isEmpty else { return nil }
        return u
    }
    /// Serbest metinden ilk gecerli URL'yi ayiklar (Hizmetler menusu).
    public static func ilkUrl(metinde s: String) -> URL? {
        for parca in s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            if let u = url(String(parca)) { return u }
        }
        return nil
    }
}

// MARK: Ekran goruntusu (18.3)

public enum EkranGoruntusu {
    public static let onekler = ["screenshot", "ekran resmi", "ekran görüntüsü", "ekran goruntusu", "bildschirmfoto"]
    public static let uzantilar: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif"]

    /// Ad kalibi: gizli/yarim dosya degil, resim uzantisi, bilinen onekle baslar (macOS dilinden bagimsiz).
    public static func adUygun(_ ad: String) -> Bool {
        guard !ad.hasPrefix("."), !ad.hasSuffix(".part") else { return false }
        let ext = (ad as NSString).pathExtension.lowercased()
        guard uzantilar.contains(ext) else { return false }
        let k = ad.lowercased()
        return onekler.contains { k.hasPrefix($0) }
    }
}

// MARK: Telefonu bul (18.4)

public enum BulSinir {
    public static let varsayilanSn = 30
    public static let enFazlaSn = 120
}

// MARK: Medya (18.5)

public struct MedyaDurum: Codable, Equatable, Sendable {
    public var uygulama: String?
    public var baslik: String?
    public var sanatci: String?
    public var caliyor: Bool?
    public var sureMs: Int64?
    public var konumMs: Int64?
    /// base64 JPEG, <= 48 KiB.
    public var kapak: String?
    /// Cikis sesi 0-100 (18.7).
    public var ses: Int?
    public var sessiz: Bool?

    public init(uygulama: String? = nil, baslik: String? = nil, sanatci: String? = nil, caliyor: Bool? = nil,
                sureMs: Int64? = nil, konumMs: Int64? = nil, kapak: String? = nil,
                ses: Int? = nil, sessiz: Bool? = nil) {
        self.uygulama = uygulama; self.baslik = baslik; self.sanatci = sanatci; self.caliyor = caliyor
        self.sureMs = sureMs; self.konumMs = konumMs; self.kapak = kapak
        self.ses = ses; self.sessiz = sessiz
    }

    /// Calan yok.
    public var bos: Bool { uygulama == nil && baslik == nil }
    public static let enFazlaKapak = 48 * 1024
    public var kapakVerisi: Data? {
        guard let k = kapak, let d = Data(base64Encoded: k), d.count <= Self.enFazlaKapak else { return nil }
        return d
    }
}

public enum MedyaKomut: String, Codable, Sendable, CaseIterable {
    case oynat, duraklat, degistir, sonraki, onceki, sessiz
    case sesArti = "ses+"
    case sesEksi = "ses-"
}

/// Medya komutunun Mac'te nasil uygulanacagi.
public enum MedyaEslem: Equatable, Sendable {
    /// NX_KEYTYPE_* (sistem tanimli medya tusu).
    case tus(Int)
    /// Cikis sesine eklenecek yuzde puani.
    case ses(Int)
    /// Cikis sesini kapat / ac.
    case sessizDegistir

    public static let tusOynat = 16, tusSonraki = 17, tusOnceki = 18
    public static let sesAdimi = 6

    public static func eslem(_ k: MedyaKomut) -> MedyaEslem {
        switch k {
        case .oynat, .duraklat, .degistir: .tus(tusOynat)
        case .sonraki: .tus(tusSonraki)
        case .onceki: .tus(tusOnceki)
        case .sesArti: .ses(sesAdimi)
        case .sesEksi: .ses(-sesAdimi)
        case .sessiz: .sessizDegistir
        }
    }
}
