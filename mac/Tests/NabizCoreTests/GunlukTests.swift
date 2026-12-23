import Testing
import Foundation
@testable import NabizCore

private func roundTrip(_ m: PeerMessage, id: Int? = nil) throws -> PeerMessage {
    try PeerCodec.decode(try PeerCodec.encode(PeerEnvelope(m, id: id))).message
}

@Test func yeniMesajlarKodlanirVeCozulur() throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    let msgs: [PeerMessage] = [
        .pano(PanoMesaj.metin("merhaba", ts: 5)!),
        .pano(PanoMesaj.resim(png: png, ts: 6)!),
        .linkAc(url: "https://abdulkadir.dev/x"),
        .bul(sure: 45), .bul(sure: nil), .bulDur,
        .medyaDurum(MedyaDurum(uygulama: "Spotify", baslik: "A", sanatci: "B", caliyor: true, sureMs: 1000, konumMs: 10, kapak: "AAAA")),
        .medyaDurum(MedyaDurum()),
        .medyaKomut(.sesArti), .medyaKomut(.oynat),
        .aktarTeklif(AktarTeklif(aid: "a", dosyalar: [AktarDosya(fid: 0, ad: "Screenshot 1.png", boyut: 3, tur: "image/png")], toplam: 3, oto: "ekran")),
    ]
    for m in msgs { #expect(try roundTrip(m) == m) }
}

@Test func bosMedyaDurumAlansizYazilir() throws {
    let d = try PeerCodec.encode(PeerEnvelope(.medyaDurum(MedyaDurum())))
    #expect(String(decoding: d, as: UTF8.self) == #"{"t":"medya.durum"}"#)
}

@Test func bulSuresiEnFazla120() throws {
    let d = Data(#"{"t":"bul","sure":999}"#.utf8)
    #expect(try PeerCodec.decode(d).message == .bul(sure: 120))
}

@Test func panoParolaTuruFiltresi() {
    #expect(PanoFiltre.gonderilebilir(turler: ["public.utf8-plain-text"]))
    #expect(!PanoFiltre.gonderilebilir(turler: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
    #expect(!PanoFiltre.gonderilebilir(turler: ["org.nspasteboard.TransientType"]))
    #expect(!PanoFiltre.gonderilebilir(turler: ["com.agilebits.onepassword"]))
}

@Test func panoGeriYansimaAyniOzetiGeriYollamaz() {
    var g = PanoGeriYansima()
    let o = PanoMesaj.metin("abc", ts: 1)!.ozet!
    g.yazildi(ozet: o)               // telefondan geldi, panoya yazildi
    let geri = g.gonder(ozet: o)     // Mac yoklamasi ayni icerigi gorur: geri yollanmaz
    #expect(!geri)
    let yeni = PanoMesaj.metin("xyz", ts: 2)!.ozet!
    let ilk = g.gonder(ozet: yeni)
    let ikinci = g.gonder(ozet: yeni)   // ayni icerik ikinci kez gitmez
    #expect(ilk)
    #expect(!ikinci)
}

@Test func panoBoyutSiniri() {
    #expect(PanoMesaj.metin(String(repeating: "a", count: PanoMesaj.enFazlaMetin), ts: 0) != nil)
    #expect(PanoMesaj.metin(String(repeating: "a", count: PanoMesaj.enFazlaMetin + 1), ts: 0) == nil)
    #expect(PanoMesaj.resim(png: Data(count: PanoMesaj.enFazlaResim + 1), ts: 0) == nil)
    #expect(PanoMesaj.resim(png: Data(count: 10), ts: 0)?.gecerli == true)
    #expect(PanoMesaj(tur: .resim, resim: "!!!", ts: 0).gecerli == false)
}

@Test func linkSemaDogrulama() {
    #expect(LinkDogrula.url("https://example.com/a?b=1") != nil)
    #expect(LinkDogrula.url("http://example.com") != nil)
    #expect(LinkDogrula.url("file:///etc/passwd") == nil)
    #expect(LinkDogrula.url("javascript:alert(1)") == nil)
    #expect(LinkDogrula.url("tel:+905310000000") == nil)
    #expect(LinkDogrula.url("https://") == nil)
    #expect(LinkDogrula.url("") == nil)
    #expect(LinkDogrula.url("https://a.com/" + String(repeating: "x", count: 4096)) == nil)
    #expect(LinkDogrula.ilkUrl(metinde: "bak: https://a.com/x tamam")?.host == "a.com")
    #expect(LinkDogrula.ilkUrl(metinde: "link yok") == nil)
}

@Test func ekranGoruntusuAdKalibi() {
    #expect(EkranGoruntusu.adUygun("Screenshot 2026-11-26 at 14.03.11.png"))
    #expect(EkranGoruntusu.adUygun("Ekran Resmi 2026-11-26 14.03.11.png"))
    #expect(EkranGoruntusu.adUygun("Bildschirmfoto 2026-11-26 um 14.03.11.png"))
    #expect(!EkranGoruntusu.adUygun(".Screenshot 2026-11-26.png"))
    #expect(!EkranGoruntusu.adUygun("Screenshot 2026-11-26.png.part"))
    #expect(!EkranGoruntusu.adUygun("rapor.png"))
    #expect(!EkranGoruntusu.adUygun("Screenshot notlari.txt"))
}

@Test func otoEkranYalnizResimdeKabul() {
    let img = [AktarDosya(fid: 0, ad: "Screenshot a.png", boyut: 1, tur: "image/png")]
    let pdf = [AktarDosya(fid: 0, ad: "a.pdf", boyut: 1, tur: "application/pdf")]
    #expect(AktarTeklif(aid: "a", dosyalar: img, toplam: 1, oto: "ekran").otoEkranKabul)
    #expect(!AktarTeklif(aid: "a", dosyalar: img, toplam: 1).otoEkranKabul)
    #expect(!AktarTeklif(aid: "a", dosyalar: pdf, toplam: 1, oto: "ekran").otoEkranKabul)
    #expect(!AktarTeklif(aid: "a", dosyalar: img, toplam: 1, oto: "baska").otoEkranKabul)
}

@Test func medyaKomutEslemesi() {
    #expect(MedyaEslem.eslem(.oynat) == .tus(16))
    #expect(MedyaEslem.eslem(.duraklat) == .tus(16))
    #expect(MedyaEslem.eslem(.degistir) == .tus(16))
    #expect(MedyaEslem.eslem(.sonraki) == .tus(17))
    #expect(MedyaEslem.eslem(.onceki) == .tus(18))
    #expect(MedyaEslem.eslem(.sesArti) == .ses(6))
    #expect(MedyaEslem.eslem(.sesEksi) == .ses(-6))
    #expect(MedyaKomut(rawValue: "ses+") == .sesArti)
    #expect(MedyaKomut(rawValue: "yok") == nil)
}
