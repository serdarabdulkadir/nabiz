import Testing
import Foundation
import SQLite3
@testable import NabizCore

// Mac telefonda (docs/protokol.md bolum 23). Ortak ornekler: docs/fixtures/messages.json.

private func fixtures(file: String = #filePath) throws -> [String: [String: Any]] {
    var url = URL(fileURLWithPath: file)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let d = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/messages.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
    let items = try #require(root["ornekler"] as? [[String: Any]])
    var out: [String: [String: Any]] = [:]
    for i in items { if let ad = i["ad"] as? String, let j = i["json"] as? [String: Any] { out[ad] = j } }
    return out
}

private func coz(_ j: [String: Any]) throws -> PeerEnvelope {
    try PeerCodec.decode(try JSONSerialization.data(withJSONObject: j))
}

private func geciciKlasor() throws -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-3b-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

// MARK: Mesajlar

@Test func dalga3bOrnekleriCozulur() throws {
    let f = try fixtures()
    for ad in ["mac-notif", "mac-notif-yalniz-baslik", "macdosya-liste", "macdosya-liste-kok", "macdosya-sayfa", "macdosya-iste",
               "macdosya-kucuk-istek", "macdosya-kucuk-yanit", "macdosya-izin-yok", "macdosya-yol-gecersiz", "ekran-iste",
               "ekran-iste-varsayilan", "ekran-goruntu", "ekran-izin-yok", "konum-iste", "konum", "konum-pilsiz", "konum-izin-yok"] {
        #expect(f[ad] != nil, "\(ad) yok")
    }
    let n = try coz(try #require(f["mac-notif"]))
    #expect(n.message == .macNotif(MacNotif(anahtar: "4812", uygulama: "Mesajlar", paket: "com.apple.MobileSMS",
                                            baslik: "Ayşe", alt: "iMessage", metin: "Akşam geliyor musun?", zaman: 1_795_000_000)))
    let l = try coz(try #require(f["macdosya-liste"]))
    #expect(l.id == 61 && l.message == .macdosyaListe(DosyaListe(yol: "Documents/Projeler", ofset: 0, adet: 200)))
    #expect(try coz(try #require(f["macdosya-iste"])).message == .macdosyaIste(yollar: ["Documents/Projeler/rapor.pdf", "Pictures/Tatil"]))
    let e = try coz(try #require(f["ekran-iste-varsayilan"]))
    guard case .ekranIste(let ei) = e.message else { Issue.record("ekran.iste"); return }
    #expect(ei.etkinEn == 1280 && ei.etkinKalite == 0.7)
    #expect(try coz(try #require(f["konum-iste"])).message == .konumIste)
    let k = try coz(try #require(f["konum"]))
    #expect(k.message == .konum(TelKonum(lat: 41.0082, lon: 28.9784, dogruluk: 12.5, zaman: 1_795_000_200, pil: 64)))
    let iy = try coz(try #require(f["ekran-izin-yok"]))
    #expect(iy.message == .error(PeerError(kod: "izin_yok", mesaj: "ekran")))
}

@Test func ekranIstegiSinirlanir() {
    #expect(EkranIste(en: 100, kalite: 5).etkinEn == 320)
    #expect(EkranIste(en: 10_000).etkinEn == 3840)
    #expect(EkranIste(kalite: 5).etkinKalite == 1)
    #expect(TelKonum(lat: 91, lon: 0, dogruluk: 1, zaman: 0).gecerli == false)
}

// MARK: Plist ve veritabani

private func ornekPlist(app: String = "com.apple.MobileSMS", titl: String? = "Ayşe", subt: String? = nil, body: String? = "Merhaba",
                        date: Double = 800_000_000) throws -> Data {
    var req: [String: Any] = [:]
    if let titl { req["titl"] = titl }
    if let subt { req["subt"] = subt }
    if let body { req["body"] = body }
    let kok: [String: Any] = ["app": app, "req": req, "date": date, "uuid": Data([1, 2, 3])]
    return try PropertyListSerialization.data(fromPropertyList: kok, format: .binary, options: 0)
}

@Test func ikiliPlistCozulur() throws {
    let veri = try ornekPlist(subt: "  ")
    #expect(veri.prefix(6) == Data("bplist".utf8))
    let ic = try #require(BildirimPlist.coz(veri))
    #expect(ic.paket == "com.apple.MobileSMS" && ic.baslik == "Ayşe" && ic.alt == nil && ic.metin == "Merhaba")
    #expect(ic.tarih == Date(timeIntervalSinceReferenceDate: 800_000_000))
    #expect(BildirimPlist.coz(Data("bozuk".utf8)) == nil)
}

@Test func bildirimVeritabaniKopyadanOkunur() throws {
    let k = try geciciKlasor()
    defer { try? FileManager.default.removeItem(at: k) }
    let db = k.appendingPathComponent("db")
    var h: OpaquePointer?
    #expect(sqlite3_open(db.path, &h) == SQLITE_OK)
    sqlite3_exec(h, "CREATE TABLE app (app_id INTEGER PRIMARY KEY, identifier TEXT); CREATE TABLE record (rec_id INTEGER PRIMARY KEY, app_id INTEGER, data BLOB, delivered_date REAL); INSERT INTO app VALUES (1, 'com.apple.MobileSMS'), (2, 'com.apple.iCal');", nil, nil, nil)
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (rid, app, veri) in [(5, 1, try ornekPlist()), (6, 2, try ornekPlist(app: "com.apple.iCal", titl: "Toplantı", body: nil)), (7, 1, try ornekPlist(body: "İkinci"))] {
        var st: OpaquePointer?
        sqlite3_prepare_v2(h, "INSERT INTO record (rec_id, app_id, data, delivered_date) VALUES (?, ?, ?, 0)", -1, &st, nil)
        sqlite3_bind_int64(st, 1, Int64(rid)); sqlite3_bind_int64(st, 2, Int64(app))
        _ = veri.withUnsafeBytes { sqlite3_bind_blob(st, 3, $0.baseAddress, Int32(veri.count), transient) }
        #expect(sqlite3_step(st) == SQLITE_DONE)
        sqlite3_finalize(st)
    }
    sqlite3_close(h)

    let kopya = try BildirimDB.kopyala(db, hedef: k.appendingPathComponent("kopya"))
    #expect(kopya != db)
    #expect(try BildirimDB.enBuyukRecId(kopya) == 7)
    let yeni = try BildirimDB.oku(kopya, sonra: 5)
    #expect(yeni.map(\.recId) == [6, 7])
    #expect(yeni[0].paket == "com.apple.iCal" && yeni[0].baslik == "Toplantı" && yeni[0].metin == nil)
    #expect(try BildirimDB.oku(kopya, sonra: 0, limit: 1).count == 1)
    #expect(BildirimDB.degisme(db) != nil)
    #expect(throws: BildirimDBHata.self) { try BildirimDB.oku(k.appendingPathComponent("yok/db"), sonra: 0) }
}

@Test func bildirimSuzgeci() {
    let kayit = MacBildirimKaydi(recId: 9, paket: "com.apple.MobileSMS", baslik: "A", metin: String(repeating: "x", count: 1500),
                                 tarih: Date(timeIntervalSince1970: 1_795_000_000))
    let m = MacBildirimSuzgec.mesaj(kayit, uygulamaAdi: "Mesajlar", kapali: [], kendiPaket: "dev.nabiz")
    #expect(m?.anahtar == "9" && m?.uygulama == "Mesajlar" && m?.metin?.count == 1000 && m?.zaman == 1_795_000_000)
    #expect(MacBildirimSuzgec.mesaj(kayit, uygulamaAdi: nil, kapali: ["com.apple.MobileSMS"], kendiPaket: nil) == nil)
    var kendi = kayit; kendi.paket = "dev.nabiz"
    #expect(MacBildirimSuzgec.mesaj(kendi, uygulamaAdi: nil, kapali: [], kendiPaket: "dev.nabiz") == nil)
    let bos = MacBildirimKaydi(recId: 1, paket: "x.y")
    #expect(MacBildirimSuzgec.mesaj(bos, uygulamaAdi: nil, kapali: [], kendiPaket: nil) == nil)
    #expect(MacBildirimSuzgec.mesaj(MacBildirimKaydi(recId: 2, paket: "x.y", alt: "s"), uygulamaAdi: nil, kapali: [], kendiPaket: nil)?.uygulama == "x.y")
}

@Test func kilitliBostaKarari() {
    #expect(MacBildirimKosul.gonder(yalnizKilitliBosta: false, kilitli: false, bostaSn: 0))
    #expect(!MacBildirimKosul.gonder(yalnizKilitliBosta: true, kilitli: false, bostaSn: 119))
    #expect(MacBildirimKosul.gonder(yalnizKilitliBosta: true, kilitli: false, bostaSn: 120))
    #expect(MacBildirimKosul.gonder(yalnizKilitliBosta: true, kilitli: true, bostaSn: 0))
}

// MARK: Yol guvenligi

@Test func macDosyaYoluKurallari() {
    #expect(MacDosyaYolu.gecerli(""))
    #expect(MacDosyaYolu.gecerli("Documents/Nabız/a b.txt"))
    for y in ["/etc", "..", "a/../b", "a/./b", "a//b", "a/", ".ssh", "a/.git/x", "a\\b", "a\u{0}b"] {
        #expect(!MacDosyaYolu.gecerli(y), "\(y)")
    }
}

@Test func macDosyaKokDisiVeSembolikBagReddedilir() throws {
    let t = try geciciKlasor()
    defer { try? FileManager.default.removeItem(at: t) }
    let fm = FileManager.default
    let kok = t.appendingPathComponent("kok")
    let dis = t.appendingPathComponent("dis")
    try fm.createDirectory(at: kok.appendingPathComponent("Belgeler/Alt"), withIntermediateDirectories: true)
    try fm.createDirectory(at: kok.appendingPathComponent("Library"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dis, withIntermediateDirectories: true)
    try Data("gizli".utf8).write(to: dis.appendingPathComponent("sir.txt"))
    try Data("abc".utf8).write(to: kok.appendingPathComponent("Belgeler/rapor.pdf"))
    try Data("x".utf8).write(to: kok.appendingPathComponent("Belgeler/Alt/b.txt"))
    try Data("x".utf8).write(to: kok.appendingPathComponent("Belgeler/.DS_Store"))
    try fm.createSymbolicLink(at: kok.appendingPathComponent("kacis"), withDestinationURL: dis)
    try fm.createSymbolicLink(at: kok.appendingPathComponent("Belgeler/kacis.txt"), withDestinationURL: dis.appendingPathComponent("sir.txt"))
    try fm.createSymbolicLink(at: kok.appendingPathComponent("ic"), withDestinationURL: kok.appendingPathComponent("Belgeler"))

    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "Belgeler") != nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "ic/rapor.pdf") != nil)        // kok ici bag gecerli
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "kacis") == nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "kacis/sir.txt") == nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "Belgeler/kacis.txt") == nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "../dis") == nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "yok") == nil)
    #expect(MacDosyaYolu.cozumle(kok: kok, yol: "Library", gizliKokAdlari: ["library"]) == nil)

    let kokSayfa = try MacDosyaYolu.liste(kok: kok, istek: DosyaListe(yol: ""), gizliKokAdlari: ["library"])
    #expect(kokSayfa.ogeler.map(\.ad) == ["Belgeler", "ic"])
    let s = try MacDosyaYolu.liste(kok: kok, istek: DosyaListe(yol: "Belgeler"))
    #expect(s.ogeler.map(\.ad) == ["Alt", "rapor.pdf"])
    #expect(s.ogeler[1].boyut == 3 && s.ogeler[1].tur == "application/pdf" && s.son && s.toplam == 2)
    let sayfa2 = try MacDosyaYolu.liste(kok: kok, istek: DosyaListe(yol: "Belgeler", ofset: 1, adet: 1))
    #expect(sayfa2.ogeler.map(\.ad) == ["rapor.pdf"] && sayfa2.son)
    #expect(throws: MacDosyaHata.yolGecersiz) { try MacDosyaYolu.liste(kok: kok, istek: DosyaListe(yol: "kacis")) }
    #expect(throws: MacDosyaHata.yolGecersiz) { try MacDosyaYolu.liste(kok: kok, istek: DosyaListe(yol: "Belgeler/rapor.pdf")) }

    let gonder = MacDosyaYolu.dosyalar(kok: kok, yollar: ["Belgeler", "kacis/sir.txt", "../dis/sir.txt"])
    #expect(gonder.map(\.lastPathComponent).sorted() == ["b.txt", "rapor.pdf"])
}

// MARK: JPEG sigdirma

@Test func jpegSigdirmaKaliteSonraBoyut() {
    // Sahte kodlayici: bayt = en * kalite * 1000.
    var denemeler: [(Int, Double)] = []
    let r = JpegSigdirma.sigdir(en: 1280, kalite: 0.7, sinir: 500_000) { w, q in
        denemeler.append((w, q)); return Data(count: Int(Double(w) * q * 1000))
    }
    // 1280: 0.7 0.6 0.5 0.4 0.3 hepsi > 500k (0.3 -> 384k sigar).
    #expect(r?.en == 1280 && r?.kalite == 0.3)
    #expect(denemeler.map(\.1) == [0.7, 0.6, 0.5, 0.4, 0.3])

    // Kaliteden bagimsiz boyut: 1280'de 5 kalite denemesi, sonra 960 @ 0.7 (6. deneme) sigar.
    var n = 0
    let r2 = JpegSigdirma.sigdir(en: 1280, kalite: 0.7, sinir: 1_000_000) { w, _ in n += 1; return Data(count: w * 1000) }
    #expect(r2?.en == 960 && r2?.kalite == 0.7 && n == 6)

    #expect(JpegSigdirma.sigdir(en: 1280, kalite: 0.7, sinir: 10) { w, q in Data(count: Int(Double(w) * q * 1000)) } == nil)
    #expect(JpegSigdirma.sigdir(en: 1280, kalite: 0.7) { _, _ in Data(count: 100) }?.kalite == 0.7)
    var en: [Int] = []
    _ = JpegSigdirma.sigdir(en: 400, kalite: 0.2, sinir: 1) { w, _ in en.append(w); return Data(count: 10) }
    #expect(en == [400, 320])     // kalite 0.3 altinda: dogrudan boyut kuculur, 320'de durur
    #expect(JpegSigdirma.yukseklik(kaynakW: 2560, kaynakH: 1600, en: 1280) == 800)
}

// MARK: Kamera yonu (22.1 ek)

@Test func kameraYonMesajiVeOdakDonusumu() throws {
    let y = try #require(KameraYon.coz(Data(#"{"t":"yon","derece":90,"ayna":true}"#.utf8)))
    #expect(y == KameraYon(derece: 90, ayna: true))
    #expect(KameraYon.coz(y.json) == y)
    #expect(KameraYon.coz(Data(#"{"t":"yon","derece":45}"#.utf8)) == nil)
    #expect(KameraYon.coz(Data(#"{"t":"cozunurluk","w":1,"h":1}"#.utf8)) == nil)
    #expect(KameraYon.coz(Data(#"{"t":"yon","derece":180}"#.utf8)) == KameraYon(derece: 180, ayna: false))
    #expect(y.gorunen(w: 1920, h: 1080) == (1080, 1920))
    // Saat yonunde 90: sensor sol ustu (0,0) gorunende sag ustte (1,0).
    #expect(KameraYon(derece: 90).sensore(u: 1, v: 0) == (0, 0))
    #expect(KameraYon(derece: 270).sensore(u: 0, v: 1) == (0, 0))
    #expect(KameraYon(derece: 180).sensore(u: 1, v: 1) == (0, 0))
    #expect(KameraYon(derece: 0, ayna: true).sensore(u: 0.25, v: 0.5) == (0.75, 0.5))
    #expect(KameraYon(derece: 90, ayna: true).sensore(u: 0, v: 0) == (0, 0))
    #expect(KameraYon(derece: 450).derece == 90)
}
