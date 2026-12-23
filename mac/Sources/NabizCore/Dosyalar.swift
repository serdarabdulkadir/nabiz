import Foundation

// Dalga 2: telefon dosyalari, fotograf yedekleme, SMS (docs/protokol.md bolum 19). Hepsi yalniz bellekte tutulur.

// MARK: Dosyalar (19.1)

public struct DosyaListe: Codable, Equatable, Sendable {
    public var yol: String
    public var ofset: Int?
    public var adet: Int?
    public static let varsayilanAdet = 200
    public static let enFazlaAdet = 500
    public init(yol: String, ofset: Int? = nil, adet: Int? = nil) { self.yol = yol; self.ofset = ofset; self.adet = adet }
}

public struct DosyaOge: Codable, Equatable, Sendable, Identifiable {
    public var ad: String
    public var klasor: Bool
    public var boyut: Int64?
    /// epoch sn
    public var degisme: Int64
    public var tur: String?
    public var id: String { ad }
    public init(ad: String, klasor: Bool, boyut: Int64? = nil, degisme: Int64, tur: String? = nil) {
        self.ad = ad; self.klasor = klasor; self.boyut = boyut; self.degisme = degisme; self.tur = tur
    }
}

public struct DosyaSayfa: Codable, Equatable, Sendable {
    public var yol: String
    public var ofset: Int
    public var toplam: Int
    public var son: Bool
    public var ogeler: [DosyaOge]
    public init(yol: String, ofset: Int, toplam: Int, son: Bool, ogeler: [DosyaOge]) {
        self.yol = yol; self.ofset = ofset; self.toplam = toplam; self.son = son; self.ogeler = ogeler
    }
}

public struct DosyaKucuk: Codable, Equatable, Sendable {
    public var yol: String
    /// Yalniz yanitta: base64 JPEG (<= 32 KiB, 160 px).
    public var jpeg: String?
    public init(yol: String, jpeg: String? = nil) { self.yol = yol; self.jpeg = jpeg }
    public static let enFazlaJpegBayt = 32 * 1024
}

/// Telefon dosya yolu kurallari (kokten goreli). Mac gondermeden once, telefon aldiktan sonra dogrular.
public enum DosyaYolu {
    public static let enFazlaUzunluk = 1024
    public static let enFazlaIstek = 200

    /// Bos yol = kok (gecerli). Mutlak yol, `..`, bos bilesen, NUL/kontrol karakteri, ters bolu, `Android/data` ve `Android/obb` gecersiz.
    public static func gecerli(_ yol: String) -> Bool {
        if yol.isEmpty { return true }
        guard yol.utf8.count <= enFazlaUzunluk, !yol.hasPrefix("/"), !yol.contains("\\"),
              !yol.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        let parts = yol.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.contains(where: { $0.isEmpty || $0 == ".." || $0 == "." }) { return false }
        if parts.count >= 2, parts[0].lowercased() == "android", ["data", "obb"].contains(parts[1].lowercased()) { return false }
        return true
    }

    /// Klasor yoluna ad ekler ("" + "a" -> "a").
    public static func birlestir(_ klasor: String, _ ad: String) -> String { klasor.isEmpty ? ad : klasor + "/" + ad }

    /// Bir ust klasor ("a/b" -> "a", "a" -> "", "" -> "").
    public static func ust(_ yol: String) -> String {
        guard let i = yol.lastIndex(of: "/") else { return "" }
        return String(yol[..<i])
    }

    /// Yol cubugu bilesenleri: [(ad, yol)].
    public static func kirinti(_ yol: String) -> [(ad: String, yol: String)] {
        var acc = "", out: [(String, String)] = []
        for p in yol.split(separator: "/") { acc = birlestir(acc, String(p)); out.append((String(p), acc)) }
        return out
    }
}

// MARK: Fotograf yedekleme (19.2)

public struct YedekDurum: Codable, Equatable, Sendable {
    public var bekleyen: Int
    public var toplam: Int
    /// epoch sn
    public var son: Int64?
    public var calisiyor: Bool
    public init(bekleyen: Int, toplam: Int, son: Int64? = nil, calisiyor: Bool) {
        self.bekleyen = bekleyen; self.toplam = toplam; self.son = son; self.calisiyor = calisiyor
    }
}

public enum YedekYol {
    /// `kok/YYYY/MM` (cekim tarihi = `degisme`, epoch sn; ms gelirse sn'ye cevrilir). `degisme` yoksa `simdi`.
    public static func klasor(kok: URL, degisme: Int64?, simdi: Date = Date(), saatDilimi: TimeZone = .current) -> URL {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = saatDilimi
        let tarih: Date
        if let d = degisme, d > 0 {
            tarih = Date(timeIntervalSince1970: TimeInterval(d > 100_000_000_000 ? d / 1000 : d))
        } else { tarih = simdi }
        let c = cal.dateComponents([.year, .month], from: tarih)
        let y = String(format: "%04d", c.year ?? 1970), m = String(format: "%02d", c.month ?? 1)
        return kok.appendingPathComponent(y, isDirectory: true).appendingPathComponent(m, isDirectory: true)
    }

    /// Hedef klasorde ayni ad (temizlenmis) + ayni boyut varsa atlanir. `mevcutBoyut(url)`: dosya boyutu (yoksa nil).
    public static func atla(dosya: AktarDosya, hedefKlasor: URL, mevcutBoyut: (URL) -> Int64?) -> Bool {
        let url = hedefKlasor.appendingPathComponent(AktarAd.temizle(dosya.ad))
        return mevcutBoyut(url) == dosya.boyut
    }

    /// Teklifteki atlanacak `fid` listesi (yanit `atla` alani).
    public static func atlananlar(teklif: AktarTeklif, kok: URL, mevcutBoyut: (URL) -> Int64?) -> [Int] {
        teklif.dosyalar.filter {
            atla(dosya: $0, hedefKlasor: klasor(kok: kok, degisme: $0.degisme), mevcutBoyut: mevcutBoyut)
        }.map(\.fid)
    }
}

// MARK: SMS (19.3)

public enum SmsSinir {
    public static let enFazlaMetin = 1600
    public static let enFazlaOnizleme = 200
    public static let konusmaAdedi = 50

    /// Gonderilecek metin: bos degil (bosluk haric), en cok 1600 karakter.
    public static func gonderilebilir(_ metin: String) -> Bool {
        let t = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && metin.count <= enFazlaMetin
    }

    /// Onizleme en cok 200 karakter.
    public static func onizleme(_ metin: String) -> String { metin.count <= enFazlaOnizleme ? metin : String(metin.prefix(enFazlaOnizleme)) }
}

public enum SmsDurum: String, Codable, Sendable { case gonderildi, basarisiz, bekliyor }

public struct SmsKonusmalarIstek: Codable, Equatable, Sendable {
    public var ofset: Int?
    public var adet: Int?
    public init(ofset: Int? = nil, adet: Int? = nil) { self.ofset = ofset; self.adet = adet }
}

public struct SmsKonusma: Codable, Equatable, Sendable, Identifiable {
    public var kid: String
    public var numara: String
    public var kisiAdi: String?
    public var son: String
    public var zaman: Int64
    public var okunmamis: Int
    public var id: String { kid }
    public init(kid: String, numara: String, kisiAdi: String? = nil, son: String, zaman: Int64, okunmamis: Int = 0) {
        self.kid = kid; self.numara = numara; self.kisiAdi = kisiAdi; self.son = son; self.zaman = zaman; self.okunmamis = okunmamis
    }
    public var baslik: String { kisiAdi.flatMap { $0.isEmpty ? nil : $0 } ?? numara }
}

public struct SmsKonusmaSayfa: Codable, Equatable, Sendable {
    public var ofset: Int
    public var toplam: Int
    public var son: Bool
    public var konusmalar: [SmsKonusma]
    public init(ofset: Int, toplam: Int, son: Bool, konusmalar: [SmsKonusma]) {
        self.ofset = ofset; self.toplam = toplam; self.son = son; self.konusmalar = konusmalar
    }
}

public struct SmsMesajlarIstek: Codable, Equatable, Sendable {
    public var kid: String
    public var once: Int64?
    public var adet: Int?
    public init(kid: String, once: Int64? = nil, adet: Int? = nil) { self.kid = kid; self.once = once; self.adet = adet }
}

public struct SmsMesaj: Codable, Equatable, Sendable, Identifiable {
    public var mid: String
    public var gelen: Bool
    public var metin: String
    public var zaman: Int64
    public var durum: SmsDurum?
    public var id: String { mid }
    public init(mid: String, gelen: Bool, metin: String, zaman: Int64, durum: SmsDurum? = nil) {
        self.mid = mid; self.gelen = gelen; self.metin = metin; self.zaman = zaman; self.durum = durum
    }
}

public struct SmsMesajSayfa: Codable, Equatable, Sendable {
    public var kid: String
    public var mesajlar: [SmsMesaj]
    public var son: Bool
    public init(kid: String, mesajlar: [SmsMesaj], son: Bool) { self.kid = kid; self.mesajlar = mesajlar; self.son = son }
}

public struct SmsGelen: Codable, Equatable, Sendable {
    public var kid: String
    public var numara: String
    public var kisiAdi: String?
    public var mesaj: SmsMesaj
    public init(kid: String, numara: String, kisiAdi: String? = nil, mesaj: SmsMesaj) {
        self.kid = kid; self.numara = numara; self.kisiAdi = kisiAdi; self.mesaj = mesaj
    }
}

public struct SmsGonder: Codable, Equatable, Sendable {
    public var istekId: String
    public var numara: String
    public var metin: String
    public init(istekId: String, numara: String, metin: String) { self.istekId = istekId; self.numara = numara; self.metin = metin }
    public var gecerli: Bool { !istekId.isEmpty && !numara.isEmpty && SmsSinir.gonderilebilir(metin) }
}

public enum SmsSonucDurum: String, Codable, Sendable { case gonderildi, basarisiz }

public struct SmsSonuc: Codable, Equatable, Sendable {
    public var istekId: String
    public var durum: SmsSonucDurum
    public var mid: String?
    public init(istekId: String, durum: SmsSonucDurum, mid: String? = nil) { self.istekId = istekId; self.durum = durum; self.mid = mid }
}
