import Foundation
import SQLite3

// Mac telefonda (docs/protokol.md bolum 23): Mac bildirimleri, Mac dosyalari, Mac ekrani, telefon konumu.
// Mesajlar PeerMessage'da; burada tipler ve saf kararlar (birim testli). Arayuz ve sistem cagrilari Nabiz hedefinde.

// MARK: 23.1 Mac bildirimleri

public struct MacNotif: Codable, Equatable, Sendable {
    public var anahtar: String
    public var uygulama: String
    public var paket: String
    public var baslik: String?
    public var alt: String?
    public var metin: String?
    /// epoch sn
    public var zaman: Int64
    public init(anahtar: String, uygulama: String, paket: String, baslik: String? = nil, alt: String? = nil, metin: String? = nil, zaman: Int64) {
        self.anahtar = anahtar; self.uygulama = uygulama; self.paket = paket
        self.baslik = baslik; self.alt = alt; self.metin = metin; self.zaman = zaman
    }
    public static let enFazlaMetin = 1000
}

/// Bildirim Merkezi veritabanindan okunan ham kayit.
public struct MacBildirimKaydi: Equatable, Sendable {
    public var recId: Int64
    public var paket: String
    public var baslik: String?
    public var alt: String?
    public var metin: String?
    public var tarih: Date?
    public init(recId: Int64, paket: String, baslik: String? = nil, alt: String? = nil, metin: String? = nil, tarih: Date? = nil) {
        self.recId = recId; self.paket = paket; self.baslik = baslik; self.alt = alt; self.metin = metin; self.tarih = tarih
    }
}

/// `record.data` ikili plist cozumu: `app`, `req.titl`, `req.subt`, `req.body`, `date` (2001'den sn).
public enum BildirimPlist {
    public struct Icerik: Equatable, Sendable {
        public var paket: String?
        public var baslik: String?
        public var alt: String?
        public var metin: String?
        public var tarih: Date?
    }

    public static func coz(_ data: Data) -> Icerik? {
        guard let kok = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let req = kok["req"] as? [String: Any] ?? [:]
        func metin(_ v: Any?) -> String? {
            guard let s = v as? String else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        var tarih: Date?
        if let d = kok["date"] as? Date { tarih = d }
        else if let n = kok["date"] as? NSNumber { tarih = Date(timeIntervalSinceReferenceDate: n.doubleValue) }
        return Icerik(paket: metin(kok["app"]), baslik: metin(req["titl"]), alt: metin(req["subt"]), metin: metin(req["body"]), tarih: tarih)
    }
}

/// "Yalniz Mac kilitliyken / bostayken ilet" karari.
public enum MacBildirimKosul {
    public static let bostaEsikSn: TimeInterval = 120

    public static func gonder(yalnizKilitliBosta: Bool, kilitli: Bool, bostaSn: TimeInterval) -> Bool {
        guard yalnizKilitliBosta else { return true }
        return kilitli || bostaSn >= bostaEsikSn
    }
}

public enum MacBildirimSuzgec {
    /// Kayit -> mesaj. Nabiz'in kendisi ve kapatilan uygulamalar haric; baslik/alt/metin hepsi bossa nil.
    public static func mesaj(_ k: MacBildirimKaydi, uygulamaAdi: String?, kapali: Set<String>, kendiPaket: String?) -> MacNotif? {
        guard !k.paket.isEmpty, !kapali.contains(k.paket), k.paket != kendiPaket else { return nil }
        guard k.baslik != nil || k.alt != nil || k.metin != nil else { return nil }
        let metin = k.metin.map { $0.count <= MacNotif.enFazlaMetin ? $0 : String($0.prefix(MacNotif.enFazlaMetin)) }
        let zaman = Int64((k.tarih ?? Date()).timeIntervalSince1970)
        let ad = uygulamaAdi?.isEmpty == false ? uygulamaAdi! : k.paket
        return MacNotif(anahtar: String(k.recId), uygulama: ad, paket: k.paket, baslik: k.baslik, alt: k.alt, metin: metin, zaman: zaman)
    }
}

public enum BildirimDBHata: Error, Equatable, Sendable { case acilamadi(Int32), sorgu(Int32) }

/// Bildirim Merkezi SQLite okuyucu. Ozgun dosyaya dokunmaz: once gecici klasore kopyalar, kopyayi okur.
public enum BildirimDB {
    public static let enFazlaYoklama = 20

    public static func varsayilanYol(ev: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        ev.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    }

    /// `db`, `db-wal`, `db-shm` degisme zamanlarinin en buyugu (yoksa nil: dosya yok ya da erisim yok).
    public static func degisme(_ db: URL) -> Date? {
        let fm = FileManager.default
        let tarihler = ["", "-wal", "-shm"].compactMap { ek -> Date? in
            (try? fm.attributesOfItem(atPath: db.path + ek))?[.modificationDate] as? Date
        }
        return tarihler.max()
    }

    /// Onceki calismadan kalan gecici kopyalari siler (acilista).
    public static func kalintiTemizle(hedef: URL) {
        try? FileManager.default.removeItem(at: hedef)
    }

    /// Ozgun dosyalari `hedef` klasore kopyalar ve kopyanin yolunu dondurur.
    public static func kopyala(_ db: URL, hedef: URL) throws -> URL {
        let fm = FileManager.default
        try GizliDosya.dizinHazirla(hedef)   // 0700: baska kullanicilar kopyayi goremez
        let kopya = hedef.appendingPathComponent("db")
        for ek in ["", "-wal", "-shm"] {
            let k = URL(fileURLWithPath: kopya.path + ek)
            try? fm.removeItem(at: k)
            let s = URL(fileURLWithPath: db.path + ek)
            if ek.isEmpty || fm.fileExists(atPath: s.path) { try fm.copyItem(at: s, to: k) }
        }
        return kopya
    }

    /// `rec_id > sonra` kayitlar, artan sirada. Kopya ozel oldugu icin WAL birlestirmesine izin verilir (ozgun dosya acilmaz).
    public static func oku(_ db: URL, sonra: Int64, limit: Int = enFazlaYoklama) throws -> [MacBildirimKaydi] {
        try baglan(db) { h in
            let sql = "SELECT r.rec_id, r.data, a.identifier FROM record r LEFT JOIN app a ON a.app_id = r.app_id WHERE r.rec_id > ? ORDER BY r.rec_id ASC LIMIT ?"
            var st: OpaquePointer?
            let rc = sqlite3_prepare_v2(h, sql, -1, &st, nil)
            guard rc == SQLITE_OK else { throw BildirimDBHata.sorgu(rc) }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_int64(st, 1, sonra)
            sqlite3_bind_int64(st, 2, Int64(max(1, limit)))
            var out: [MacBildirimKaydi] = []
            while sqlite3_step(st) == SQLITE_ROW {
                let rid = sqlite3_column_int64(st, 0)
                var veri = Data()
                if let b = sqlite3_column_blob(st, 1) { veri = Data(bytes: b, count: Int(sqlite3_column_bytes(st, 1))) }
                let kimlik = sqlite3_column_text(st, 2).map { String(cString: $0) }
                let ic = BildirimPlist.coz(veri)
                guard let paket = kimlik ?? ic?.paket else { continue }
                out.append(MacBildirimKaydi(recId: rid, paket: ic?.paket ?? paket, baslik: ic?.baslik, alt: ic?.alt, metin: ic?.metin, tarih: ic?.tarih))
            }
            return out
        }
    }

    public static func enBuyukRecId(_ db: URL) throws -> Int64 {
        try baglan(db) { h in
            var st: OpaquePointer?
            let rc = sqlite3_prepare_v2(h, "SELECT IFNULL(MAX(rec_id), 0) FROM record", -1, &st, nil)
            guard rc == SQLITE_OK else { throw BildirimDBHata.sorgu(rc) }
            defer { sqlite3_finalize(st) }
            return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : 0
        }
    }

    private static func baglan<T>(_ db: URL, _ islem: (OpaquePointer) throws -> T) throws -> T {
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(db.path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let h else { if let h { sqlite3_close(h) }; throw BildirimDBHata.acilamadi(rc) }
        defer { sqlite3_close(h) }
        return try islem(h)
    }
}

// MARK: 23.2 Mac dosyalari

public enum MacDosyaHata: Error, Equatable, Sendable { case yolGecersiz }

/// Telefondan gelen Mac dosya yolu kurallari (kokten goreli).
public enum MacDosyaYolu {
    public static let enFazlaDosya = 2000

    /// Bos yol = kok. Mutlak yol, `..`, `.`, bos bilesen, ters bolu, kontrol karakteri ve `.` ile baslayan (gizli) bilesen gecersiz.
    public static func gecerli(_ yol: String) -> Bool {
        if yol.isEmpty { return true }
        guard yol.utf8.count <= DosyaYolu.enFazlaUzunluk, !yol.hasPrefix("/"), !yol.contains("\\"),
              !yol.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        return !yol.split(separator: "/", omittingEmptySubsequences: false).contains { $0.isEmpty || $0.hasPrefix(".") }
    }

    /// Sembolik baglari cozulmus gercek yol (yoksa nil).
    public static func gercek(_ url: URL) -> String? {
        guard let p = realpath(url.path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    static func icinde(_ yol: String, kok: String) -> Bool { yol == kok || yol.hasPrefix(kok.hasSuffix("/") ? kok : kok + "/") }

    /// Goreli yolu kok altinda gercek bir URL'ye cozer; kok disi (sembolik bag dahil), gizli kok adi ya da yok ise nil.
    public static func cozumle(kok: URL, yol: String, gizliKokAdlari: Set<String> = []) -> URL? {
        guard gecerli(yol), let kokGercek = gercek(kok) else { return nil }
        if let ilk = yol.split(separator: "/").first, gizliKokAdlari.contains(String(ilk).lowercased()) { return nil }
        let hedef = yol.isEmpty ? URL(fileURLWithPath: kokGercek) : URL(fileURLWithPath: kokGercek).appendingPathComponent(yol)
        guard let g = gercek(hedef), icinde(g, kok: kokGercek) else { return nil }
        return URL(fileURLWithPath: g)
    }

    /// Klasor sayfasi: gizliler ve kok disina cikan sembolik baglar haric, klasorler once, ada gore.
    public static func liste(kok: URL, istek: DosyaListe, gizliKokAdlari: Set<String> = []) throws -> DosyaSayfa {
        guard let klasor = cozumle(kok: kok, yol: istek.yol, gizliKokAdlari: gizliKokAdlari), let kokGercek = gercek(kok) else {
            throw MacDosyaHata.yolGecersiz
        }
        var dizin: ObjCBool = false
        guard FileManager.default.fileExists(atPath: klasor.path, isDirectory: &dizin), dizin.boolValue else { throw MacDosyaHata.yolGecersiz }
        let adlar = (try? FileManager.default.contentsOfDirectory(atPath: klasor.path)) ?? []
        var ogeler: [DosyaOge] = []
        for ad in adlar where !ad.hasPrefix(".") {
            if istek.yol.isEmpty, gizliKokAdlari.contains(ad.lowercased()) { continue }
            let u = klasor.appendingPathComponent(ad)
            guard let g = gercek(u), icinde(g, kok: kokGercek),
                  let a = try? FileManager.default.attributesOfItem(atPath: g) else { continue }
            let kl = (a[.type] as? FileAttributeType) == .typeDirectory
            let degisme = Int64(((a[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970)
            ogeler.append(DosyaOge(ad: ad, klasor: kl, boyut: kl ? nil : (a[.size] as? NSNumber)?.int64Value,
                                   degisme: degisme, tur: kl ? nil : AktarMime.tur(ad)))
        }
        ogeler.sort { a, b in
            if a.klasor != b.klasor { return a.klasor }
            return a.ad.localizedStandardCompare(b.ad) == .orderedAscending
        }
        let adet = min(max(1, istek.adet ?? DosyaListe.varsayilanAdet), DosyaListe.enFazlaAdet)
        let ofset = min(max(0, istek.ofset ?? 0), ogeler.count)
        let son = min(ogeler.count, ofset + adet)
        return DosyaSayfa(yol: istek.yol, ofset: ofset, toplam: ogeler.count, son: son >= ogeler.count, ogeler: Array(ogeler[ofset..<son]))
    }

    /// `macdosya.iste` yollari -> gonderilecek dosyalar (klasorler ozyinelemeli, gizliler ve kok disi haric, en cok 2000).
    public static func dosyalar(kok: URL, yollar: [String], gizliKokAdlari: Set<String> = []) -> [URL] {
        guard let kokGercek = gercek(kok) else { return [] }
        var out: [URL] = []
        var gorulen = Set<String>()
        func ekle(_ u: URL, derinlik: Int) {
            guard out.count < enFazlaDosya, derinlik < 32, let g = gercek(u), icinde(g, kok: kokGercek), !gorulen.contains(g) else { return }
            gorulen.insert(g)
            var dizin: ObjCBool = false
            guard FileManager.default.fileExists(atPath: g, isDirectory: &dizin) else { return }
            if dizin.boolValue {
                let adlar = ((try? FileManager.default.contentsOfDirectory(atPath: g)) ?? []).sorted()
                for ad in adlar where !ad.hasPrefix(".") { ekle(URL(fileURLWithPath: g).appendingPathComponent(ad), derinlik: derinlik + 1) }
            } else {
                out.append(URL(fileURLWithPath: g))
            }
        }
        for y in yollar.prefix(DosyaYolu.enFazlaIstek) where !y.isEmpty {
            if let u = cozumle(kok: kok, yol: y, gizliKokAdlari: gizliKokAdlari) { ekle(u, derinlik: 0) }
        }
        return out
    }
}

/// Uzantidan MIME turu (bilinmiyorsa nil).
public enum AktarMime {
    static let tablo: [String: String] = [
        "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "heic": "image/heic", "gif": "image/gif", "webp": "image/webp",
        "mp4": "video/mp4", "mov": "video/quicktime", "m4v": "video/x-m4v", "mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/wav",
        "pdf": "application/pdf", "zip": "application/zip", "txt": "text/plain", "md": "text/markdown", "json": "application/json",
        "csv": "text/csv", "html": "text/html", "doc": "application/msword", "xls": "application/vnd.ms-excel",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ]
    public static func tur(_ ad: String) -> String? {
        let ext = (ad as NSString).pathExtension.lowercased()
        return ext.isEmpty ? nil : tablo[ext]
    }
}

// MARK: 23.3 Mac ekrani

public struct EkranIste: Codable, Equatable, Sendable {
    public var en: Int?
    public var kalite: Double?
    public init(en: Int? = nil, kalite: Double? = nil) { self.en = en; self.kalite = kalite }
    public static let varsayilanEn = 1280
    public static let varsayilanKalite = 0.7
    public var etkinEn: Int { min(3840, max(JpegSigdirma.enKucukEn, en ?? Self.varsayilanEn)) }
    public var etkinKalite: Double { min(1, max(0.1, kalite ?? Self.varsayilanKalite)) }
}

public struct EkranGoruntu: Codable, Equatable, Sendable {
    public var jpeg: String
    public var w: Int
    public var h: Int
    /// epoch sn
    public var zaman: Int64
    public init(jpeg: String, w: Int, h: Int, zaman: Int64) { self.jpeg = jpeg; self.w = w; self.h = h; self.zaman = zaman }
}

// MARK: 23.2 Mac dosyasi onizleme

/// `macdosya.onizle` (tel->mac): `yol` (kokten goreli), `en?` (piksel, varsayilan 2048).
public struct MacDosyaOnizle: Codable, Equatable, Sendable {
    public var yol: String
    public var en: Int?
    public init(yol: String, en: Int? = nil) { self.yol = yol; self.en = en }

    public static let varsayilanEn = 2048
    public static let enFazlaEn = 4096
    public var etkinEn: Int { min(Self.enFazlaEn, max(JpegSigdirma.enKucukEn, en ?? Self.varsayilanEn)) }
}

/// `macdosya.onizleme` (mac->tel): JPEG (base64, <= 900 KiB, 23.3 sigdirma), boyut, MIME, PDF sayfa sayisi.
public struct MacDosyaOnizleme: Codable, Equatable, Sendable {
    public var yol: String
    public var jpeg: String
    public var w: Int
    public var h: Int
    public var tur: String
    public var sayfa: Int?
    public init(yol: String, jpeg: String, w: Int, h: Int, tur: String, sayfa: Int? = nil) {
        self.yol = yol; self.jpeg = jpeg; self.w = w; self.h = h; self.tur = tur; self.sayfa = sayfa
    }
}

/// JPEG'i bayt sinirina sigdirma (bolum 23.3): kalite 0.1 adimla 0.3'e kadar, sonra genislik %75 ve kalite bastan; en cok 8 deneme.
public enum JpegSigdirma {
    public static let enFazlaBayt = 921_600
    public static let enKucukEn = 320
    public static let enDusukKalite = 0.3
    public static let enFazlaDeneme = 8

    public struct Sonuc: Equatable, Sendable {
        public var veri: Data
        public var en: Int
        public var kalite: Double
    }

    /// `kodla(en, kalite)` verilen genislik ve kalitede JPEG uretir.
    public static func sigdir(en: Int, kalite: Double, sinir: Int = enFazlaBayt, enKucuk: Int = enKucukEn,
                              kodla: (Int, Double) -> Data?) -> Sonuc? {
        let q0 = min(1, max(0.1, kalite))
        var w = max(enKucuk, en)
        var q = q0
        for _ in 0..<enFazlaDeneme {
            guard let d = kodla(w, q) else { return nil }
            if d.count <= sinir { return Sonuc(veri: d, en: w, kalite: q) }
            let sonraki = ((q - 0.1) * 10).rounded() / 10
            if sonraki >= enDusukKalite - 0.0001 {
                q = sonraki
            } else {
                guard w > enKucuk else { return nil }
                w = max(enKucuk, Int(Double(w) * 0.75))
                q = q0
            }
        }
        return nil
    }

    /// En-boy orani korunarak hedef genislige gore yukseklik.
    public static func yukseklik(kaynakW: Int, kaynakH: Int, en: Int) -> Int {
        guard kaynakW > 0 else { return 0 }
        return max(1, Int((Double(kaynakH) * Double(en) / Double(kaynakW)).rounded()))
    }
}

// MARK: 23.4 Telefon konumu

public struct TelKonum: Codable, Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    /// metre
    public var dogruluk: Double
    /// epoch sn
    public var zaman: Int64
    public var pil: Int?
    public init(lat: Double, lon: Double, dogruluk: Double, zaman: Int64, pil: Int? = nil) {
        self.lat = lat; self.lon = lon; self.dogruluk = dogruluk; self.zaman = zaman; self.pil = pil
    }
    public var gecerli: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) && dogruluk >= 0 }
}

// MARK: 22.1 ek: kamera yonu kontrol mesaji

/// Kamera veri kanali `0x01` JSON `{"t":"yon","derece":0|90|180|270,"ayna":bool}`. `derece`: goruntuyu dik gostermek
/// icin saat yonunde dondurme acisi; `ayna`: dondurmeden SONRA yatay aynalama.
public struct KameraYon: Equatable, Sendable {
    public var derece: Int
    public var ayna: Bool
    public init(derece: Int = 0, ayna: Bool = false) {
        let d = ((derece % 360) + 360) % 360
        self.derece = [0, 90, 180, 270].contains(d) ? d : 0
        self.ayna = ayna
    }

    /// Kontrol JSON'u `yon` degilse nil.
    public static func coz(_ json: Data) -> KameraYon? {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any], o["t"] as? String == "yon",
              let d = o["derece"] as? Int, [0, 90, 180, 270].contains(d) else { return nil }
        return KameraYon(derece: d, ayna: o["ayna"] as? Bool ?? false)
    }

    public var json: Data {
        (try? JSONSerialization.data(withJSONObject: ["t": "yon", "derece": derece, "ayna": ayna], options: [.sortedKeys])) ?? Data()
    }

    public var yanYatik: Bool { derece == 90 || derece == 270 }

    /// Gorunen goruntunun boyutu (90/270'te en ve boy yer degistirir).
    public func gorunen(w: Double, h: Double) -> (w: Double, h: Double) { yanYatik ? (h, w) : (w, h) }

    /// Gorunen goruntude (sol ust 0,0; 0-1) tiklanan nokta -> sensor goruntusunde nokta (kamera.ayar odak).
    public func sensore(u: Double, v: Double) -> (x: Double, y: Double) {
        let u = ayna ? 1 - u : u
        switch derece {
        case 90: return (v, 1 - u)
        case 180: return (1 - u, 1 - v)
        case 270: return (1 - v, u)
        default: return (u, v)
        }
    }
}
