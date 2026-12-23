import Testing
import Foundation
@testable import NabizCore

// Dalga 2: dosyalar, foto yedekleme, SMS (docs/protokol.md bolum 19). Ortak ornekler: docs/fixtures/messages.json.

private func ornek(_ ad: String, file: String = #filePath) throws -> PeerEnvelope {
    var url = URL(fileURLWithPath: file)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/messages.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let items = try #require(root["ornekler"] as? [[String: Any]])
    let json = try #require(items.first { $0["ad"] as? String == ad }?["json"], "ornek yok: \(ad)")
    return try PeerCodec.decode(try JSONSerialization.data(withJSONObject: json))
}

@Test func dosyaOrnekleriCozulur() throws {
    #expect(try ornek("dosya-liste").message == .dosyaListe(DosyaListe(yol: "DCIM/Camera", ofset: 0, adet: 200)))
    #expect(try ornek("dosya-liste-kok").message == .dosyaListe(DosyaListe(yol: "")))
    guard case .dosyaSayfa(let s) = try ornek("dosya-sayfa").message else { Issue.record("dosya.sayfa"); return }
    #expect(s.son && s.toplam == 2 && s.ogeler.count == 2)
    #expect(s.ogeler[0].klasor && s.ogeler[0].boyut == nil)
    #expect(s.ogeler[1].boyut == 3_145_728 && s.ogeler[1].tur == "image/jpeg")
    #expect(try ornek("dosya-iste").message == .dosyaIste(yollar: ["DCIM/Camera/IMG_0001.jpg", "Download/Belgeler"]))
    #expect(try ornek("dosya-kucuk-istek").message == .dosyaKucuk(DosyaKucuk(yol: "DCIM/Camera/IMG_0001.jpg")))
    guard case .dosyaKucuk(let k) = try ornek("dosya-kucuk-yanit").message else { Issue.record("dosya.kucuk"); return }
    #expect(k.jpeg != nil)
}

@Test func aktarIstekYedekVeAtlaOrnekleri() throws {
    guard case .aktarTeklif(let i) = try ornek("aktar-teklif-istek").message else { Issue.record("istek"); return }
    #expect(i.oto == AktarTeklif.otoIstek && i.gecerli)
    guard case .aktarTeklif(let y) = try ornek("aktar-teklif-yedek").message else { Issue.record("yedek"); return }
    #expect(y.oto == AktarTeklif.otoYedek && y.gecerli && y.otoYedekGecerli)
    guard case .aktarYanit(let a) = try ornek("aktar-yanit-atla").message else { Issue.record("yanit"); return }
    #expect(a.kabul && a.atla == [0] && a.port == 47823)
    // atla yoksa kodlanmaz
    let d = try PeerCodec.encode(PeerEnvelope(.aktarYanit(AktarYanit(aid: "x", kabul: true))))
    #expect(!String(decoding: d, as: UTF8.self).contains("atla"))
}

@Test func yedekTeklifiGecerlilik() {
    let g = AktarDosya(fid: 0, ad: "a.jpg", boyut: 10, tur: "image/jpeg")
    #expect(AktarTeklif(aid: "a", dosyalar: [g], toplam: 10, oto: "yedek").otoYedekGecerli)
    #expect(!AktarTeklif(aid: "a", dosyalar: [g], toplam: 10).otoYedekGecerli)
    let belge = AktarDosya(fid: 0, ad: "a.pdf", boyut: 10, tur: "application/pdf")
    #expect(!AktarTeklif(aid: "a", dosyalar: [belge], toplam: 10, oto: "yedek").otoYedekGecerli)
    let cok = (0..<51).map { AktarDosya(fid: $0, ad: "\($0).jpg", boyut: 1, tur: "image/jpeg") }
    #expect(!AktarTeklif(aid: "a", dosyalar: cok, toplam: 51, oto: "yedek").otoYedekGecerli)
}

@Test func yedekDurumOrnegi() throws {
    #expect(try ornek("yedek-durum").message == .yedekDurum(YedekDurum(bekleyen: 12, toplam: 340, son: 1795000300, calisiyor: true)))
    guard case .yedekDurum(let d) = try ornek("yedek-durum-ilk").message else { Issue.record("yedek.durum"); return }
    #expect(d.son == nil && !d.calisiyor)
}

@Test func smsOrnekleriCozulur() throws {
    guard case .smsKonusmaSayfa(let s) = try ornek("sms-konusma-sayfa").message else { Issue.record("konusmaSayfa"); return }
    #expect(s.konusmalar.count == 2 && s.konusmalar[0].baslik == "Ayşe" && s.konusmalar[1].baslik == "4040")
    #expect(s.konusmalar[0].okunmamis == 1)
    guard case .smsMesajSayfa(let m) = try ornek("sms-mesaj-sayfa").message else { Issue.record("mesajSayfa"); return }
    #expect(m.kid == "12" && !m.son && m.mesajlar[0].gelen && m.mesajlar[1].durum == .gonderildi)
    guard case .smsGelen(let g) = try ornek("sms-gelen").message else { Issue.record("gelen"); return }
    #expect(g.kid == "12" && g.mesaj.gelen && g.mesaj.metin == "Geldin mi?")
    #expect(try ornek("sms-gonder").message == .smsGonder(SmsGonder(istekId: "g-1", numara: "+905551112233", metin: "Yoldayım")))
    #expect(try ornek("sms-sonuc").message == .smsSonuc(SmsSonuc(istekId: "g-1", durum: .gonderildi, mid: "903")))
    #expect(try ornek("sms-sonuc-basarisiz").message == .smsSonuc(SmsSonuc(istekId: "g-2", durum: .basarisiz)))
    #expect(try ornek("sms-konusmalar").message == .smsKonusmalar(SmsKonusmalarIstek(ofset: 0, adet: 50)))
    #expect(try ornek("sms-mesajlar").message == .smsMesajlar(SmsMesajlarIstek(kid: "12", once: 1795000400, adet: 50)))
}

@Test func yedekHedefYoluYilAy() {
    let kok = URL(fileURLWithPath: "/tmp/yedek", isDirectory: true)
    let utc = TimeZone(identifier: "UTC")!, ist = TimeZone(identifier: "Europe/Istanbul")!
    // 2023-11-30 21:30 UTC = 2023-12-01 00:30 Istanbul
    #expect(YedekYol.klasor(kok: kok, degisme: 1_701_379_800, saatDilimi: utc).path == "/tmp/yedek/2023/11")
    #expect(YedekYol.klasor(kok: kok, degisme: 1_701_379_800, saatDilimi: ist).path == "/tmp/yedek/2023/12")
    // milisaniye gelirse saniyeye cevrilir
    #expect(YedekYol.klasor(kok: kok, degisme: 1_701_379_800_000, saatDilimi: utc).path == "/tmp/yedek/2023/11")
    // tarih yoksa simdi
    let simdi = Date(timeIntervalSince1970: 1_701_379_800)
    #expect(YedekYol.klasor(kok: kok, degisme: nil, simdi: simdi, saatDilimi: utc).path == "/tmp/yedek/2023/11")
}

@Test func yedekAtlaKarari() {
    let kok = URL(fileURLWithPath: "/y", isDirectory: true)
    let a = AktarDosya(fid: 0, ad: "IMG_1.jpg", boyut: 100, tur: "image/jpeg", degisme: 1_701_379_800)
    let b = AktarDosya(fid: 1, ad: "IMG_2.jpg", boyut: 200, tur: "image/jpeg", degisme: 1_701_379_800)
    let c = AktarDosya(fid: 2, ad: "IMG_3.jpg", boyut: 300, tur: "image/jpeg", degisme: 1_701_379_800)
    let t = AktarTeklif(aid: "t", dosyalar: [a, b, c], toplam: 600, oto: "yedek")
    let klasor = YedekYol.klasor(kok: kok, degisme: 1_701_379_800)
    let var_: [String: Int64] = [
        klasor.appendingPathComponent("IMG_1.jpg").path: 100,   // ayni ad + boyut -> atla
        klasor.appendingPathComponent("IMG_2.jpg").path: 999,   // boyut farkli -> atlama
    ]
    let atlanan = YedekYol.atlananlar(teklif: t, kok: kok) { var_[$0.path] }
    #expect(atlanan == [0])
    #expect(YedekYol.atla(dosya: b, hedefKlasor: klasor) { _ in nil } == false)
}

@Test func dosyaYoluGuvenligi() {
    for ok in ["", "DCIM", "DCIM/Camera/IMG 1.jpg", "Android", "Android/media/x", "Download/a.b.c"] {
        #expect(DosyaYolu.gecerli(ok), "\(ok)")
    }
    for kotu in ["..", "../etc", "a/../b", "a/..", "/abs", "a//b", "a/", ".", "a/./b", "a\\b", "a\u{0}b",
                 "Android/data", "Android/data/com.x", "android/OBB/x", "Android/obb"] {
        #expect(!DosyaYolu.gecerli(kotu), "\(kotu)")
    }
    #expect(!DosyaYolu.gecerli(String(repeating: "a", count: 1100)))
    #expect(DosyaYolu.birlestir("", "a") == "a" && DosyaYolu.birlestir("x/y", "a") == "x/y/a")
    #expect(DosyaYolu.ust("x/y") == "x" && DosyaYolu.ust("x") == "" && DosyaYolu.ust("") == "")
    #expect(DosyaYolu.kirinti("a/b").map(\.yol) == ["a", "a/b"])
}

@Test func smsMetinSiniri() {
    #expect(SmsSinir.gonderilebilir("Merhaba"))
    #expect(!SmsSinir.gonderilebilir("   \n"))
    #expect(!SmsSinir.gonderilebilir(""))
    #expect(SmsSinir.gonderilebilir(String(repeating: "a", count: 1600)))
    #expect(!SmsSinir.gonderilebilir(String(repeating: "a", count: 1601)))
    #expect(SmsSinir.onizleme(String(repeating: "b", count: 250)).count == 200)
    #expect(SmsSinir.onizleme("kisa") == "kisa")
    #expect(SmsGonder(istekId: "1", numara: "5", metin: "x").gecerli)
    #expect(!SmsGonder(istekId: "1", numara: "", metin: "x").gecerli)
    #expect(!SmsGonder(istekId: "1", numara: "5", metin: String(repeating: "a", count: 1601)).gecerli)
}
