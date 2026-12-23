import Testing
import Foundation
@testable import NabizCore

// Akilli medya tuslari (docs/protokol.md bolum 18.7).

private func bas(_ y: inout MedyaYonlendirici, _ kod: Int, t: TimeInterval, basildi: Bool = true, tekrar: Bool = false,
                 isaretli: Bool = false, option: Bool = false, acik: Bool = true, oturum: Bool = true) -> MedyaTusKarari {
    y.isle(MedyaTusOlayi(kod: kod, basildi: basildi, tekrar: tekrar), isaretli: isaretli, option: option,
           acik: acik, oturum: oturum, simdi: t)
}

@Test func yerelCalarkenTuslarYerel() {
    var y = MedyaYonlendirici()
    y.yerelDurum(true)
    y.karsiDurum(caliyor: true, simdi: 0)
    let k = bas(&y, MedyaTus.oynat, t: 1)
    #expect(k == .gecir)
}

@Test func yalnizKarsiCalarkenButunTuslarKarsiya() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    let beklenen: [(Int, MedyaKomut)] = [(0, .sesArti), (1, .sesEksi), (7, .sessiz), (16, .degistir),
                                         (17, .sonraki), (18, .onceki), (19, .sonraki), (20, .onceki)]
    for (kod, komut) in beklenen {
        let k = bas(&y, kod, t: 1)
        #expect(k == .yutVeGonder(komut))
    }
    let parlaklik = bas(&y, 2, t: 1)
    #expect(parlaklik == .gecir)
}

@Test func durdurduktanSonra60SnYalnizOynatIleriGeri() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    y.karsiDurum(caliyor: false, simdi: 10)
    #expect(y.karsiyaMi(kod: MedyaTus.oynat, simdi: 70))
    #expect(y.karsiyaMi(kod: MedyaTus.onceki, simdi: 70))
    #expect(!y.karsiyaMi(kod: MedyaTus.sesArti, simdi: 11))
    #expect(!y.karsiyaMi(kod: MedyaTus.sessiz, simdi: 11))
    #expect(!y.karsiyaMi(kod: MedyaTus.oynat, simdi: 71))
}

@Test func yerelBaslayincaHakDuser() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    y.yerelDurum(true)
    y.karsiDurum(caliyor: false, simdi: 5)
    y.yerelDurum(false)
    #expect(!y.karsiyaMi(kod: MedyaTus.oynat, simdi: 8))
}

@Test func bayatHaberCalmiyorSayilir() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    #expect(y.karsiyaMi(kod: MedyaTus.sesArti, simdi: 15))
    #expect(!y.karsiyaMi(kod: MedyaTus.sesArti, simdi: 16))
    #expect(y.karsiyaMi(kod: MedyaTus.oynat, simdi: 16))
}

@Test func oturumAyarIzinVeOptionYerel() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    let kapali = bas(&y, 16, t: 1, acik: false)
    let oturumsuz = bas(&y, 16, t: 1, oturum: false)
    let option = bas(&y, 0, t: 1, option: true)
    #expect(kapali == .gecir)
    #expect(oturumsuz == .gecir)
    #expect(option == .gecir)
    y.oturumBitti()
    let sonra = bas(&y, 16, t: 2)
    #expect(sonra == .gecir)
}

@Test func birakmaVeTekrarBasisKarariniIzler() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    let ilk = bas(&y, 0, t: 1)
    let tekrar = bas(&y, 0, t: 1.5, tekrar: true)
    y.oturumBitti()   // basili tutarken oturum koptu
    let kopukTekrar = bas(&y, 0, t: 1.6, tekrar: true, oturum: false)
    let birakma = bas(&y, 0, t: 2, basildi: false, oturum: false)
    let ikinciBirakma = bas(&y, 0, t: 2.1, basildi: false)
    #expect(ilk == .yutVeGonder(.sesArti))
    #expect(tekrar == .yutVeGonder(.sesArti))
    #expect(kopukTekrar == .yut)
    #expect(birakma == .yut)
    #expect(ikinciBirakma == .gecir)

    y.karsiDurum(caliyor: true, simdi: 3)
    let oynat = bas(&y, 16, t: 3)
    let oynatTekrar = bas(&y, 16, t: 3.5, tekrar: true)
    #expect(oynat == .yutVeGonder(.degistir))
    #expect(oynatTekrar == .yut)
}

@Test func kendiOlayiGeriYonlendirilmez() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 0)
    let isaretli = bas(&y, 16, t: 1, isaretli: true)
    #expect(isaretli == .gecir)
    // Isaret hic ulasmiyorsa (ayri ornek): kisa pencere basma ve birakmayi bir kez gecirir.
    y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 1.9)
    y.kendiOlayi(kod: 16, simdi: 2)
    let asagi = bas(&y, 16, t: 2.1)
    let yukari = bas(&y, 16, t: 2.1, basildi: false)
    let gercek = bas(&y, 16, t: 2.2)
    #expect(asagi == .gecir)
    #expect(yukari == .gecir)
    #expect(gercek == .yutVeGonder(.degistir))
    y.kendiOlayi(kod: 17, simdi: 3)
    let gec = bas(&y, 17, t: 4)
    #expect(gec == .yutVeGonder(.sonraki))
}

@Test func calmaSuzgeci() {
    var s = CalmaSuzgeci()
    var v = s.besle(true, simdi: 0)
    #expect(!v)
    v = s.besle(false, simdi: 1)     // kisa sistem sesi
    #expect(!v)
    s.besle(true, simdi: 2)
    v = s.besle(true, simdi: 3.4)
    #expect(!v)
    v = s.besle(true, simdi: 3.5)
    #expect(v)
    s.besle(false, simdi: 10)
    v = s.besle(false, simdi: 11.9)
    #expect(v)
    v = s.besle(false, simdi: 12)
    #expect(!v)
}

@Test func macMedyaBildirimiDegisinceVeCalarken5Sn() {
    var b = MacMedyaBildirici()
    let ilk = b.yeni(caliyor: false, ses: 40, sessiz: false, simdi: 0)
    let ayni = b.yeni(caliyor: false, ses: 40, sessiz: false, simdi: 20)
    let calar = b.yeni(caliyor: true, ses: 40, sessiz: false, simdi: 21)
    let erken = b.yeni(caliyor: true, ses: 40, sessiz: false, simdi: 25)
    let yineleme = b.yeni(caliyor: true, ses: 40, sessiz: false, simdi: 26)
    let zorla = b.yeni(caliyor: true, ses: 40, sessiz: false, zorla: true, simdi: 26.1)
    #expect(ilk != nil && calar != nil && yineleme != nil && zorla != nil)
    #expect(ayni == nil && erken == nil)
}

@Test func medyaTusuData1Cozumu() {
    #expect(MedyaTusOlayi.coz(altTur: 8, data1: (16 << 16) | (0xA << 8)) == MedyaTusOlayi(kod: 16, basildi: true))
    #expect(MedyaTusOlayi.coz(altTur: 8, data1: (17 << 16) | (0xB << 8)) == MedyaTusOlayi(kod: 17, basildi: false))
    #expect(MedyaTusOlayi.coz(altTur: 8, data1: (1 << 16) | (0xA << 8) | 1) == MedyaTusOlayi(kod: 1, basildi: true, tekrar: true))
    #expect(MedyaTusOlayi.coz(altTur: 7, data1: (16 << 16) | (0xA << 8)) == nil)
    #expect(MedyaTusOlayi.coz(altTur: 8, data1: 16 << 16) == nil)
}

@Test func macMedyaFixtureleri() throws {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/messages.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let items = try #require(root["ornekler"] as? [[String: Any]])
    func mesaj(_ ad: String) throws -> PeerMessage {
        let json = try #require(items.first { $0["ad"] as? String == ad }?["json"])
        return try PeerCodec.decode(try JSONSerialization.data(withJSONObject: json)).message
    }
    #expect(try mesaj("medya-durum-mac") == .medyaDurum(MedyaDurum(caliyor: true, ses: 40, sessiz: false)))
    #expect(try mesaj("medya-komut-sessiz") == .medyaKomut(.sessiz))
    #expect(MedyaEslem.eslem(.sessiz) == .sessizDegistir)
}

@Test func isaretGelinceGercekTusKendiOlayiSanilmaz() {
    var y = MedyaYonlendirici()
    y.karsiDurum(caliyor: true, simdi: 10)
    y.kendiOlayi(kod: MedyaTus.oynat, simdi: 10)
    let bas = MedyaTusOlayi(kod: MedyaTus.oynat, basildi: true)
    #expect(y.isle(bas, isaretli: true, option: false, acik: true, oturum: true, simdi: 10.01) == .gecir)
    // Kendi olayindan hemen sonra gercek basis karsiya gider.
    #expect(y.isle(bas, isaretli: false, option: false, acik: true, oturum: true, simdi: 10.1) == .yutVeGonder(.degistir))
}
