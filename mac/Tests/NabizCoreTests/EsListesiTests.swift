import Testing
import Foundation
@testable import NabizCore

// docs/protokol.md bolum 26 / coklu cihaz plani bolum 2: es listesi, pin tasima (5 kural), coklu slot, pano halkasi.

private func anahtar(_ n: UInt8) -> Data { Data(repeating: n, count: 65) }
private func kayit(_ n: UInt8, ad: String = "Tel", id: String? = nil, izin: [String: Bool] = [:]) -> EsKaydi {
    EsKaydi(anahtar: anahtar(n), cihazId: id, ad: ad, model: "M\(n)", izinler: izin)
}
private func liste(_ nesil: Int, _ ns: [UInt8], birincil: UInt8? = nil, ayna: UInt8? = nil) -> EsListesi {
    EsListesi(nesil: nesil, aynaAnahtar: (ayna ?? birincil ?? ns.first).map(anahtar), birincil: (birincil ?? ns.first).map(anahtar),
              esler: ns.map { kayit($0) })
}
private func pin(_ n: UInt8) -> EskiPin { EskiPin(key: anahtar(n), name: "Tel", model: "M\(n)") }
private func veri(_ l: EsListesi) -> Data { try! JSONEncoder().encode(l) }
private func gecici() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-es-\(UUID().uuidString)")
    return u
}

/// Degisen (mutating) cagrilari `#expect` makrosu disinda degerlendirmek icin.
private func ok(_ kosul: Bool, line: Int = #line) { #expect(kosul, "satir \(line)") }

// MARK: Veri modeli

@Test func asamaAdaEnFazlaBirEs() {
    #expect(EsListesi.enFazla == 1)
    var l = EsListesi()
    ok(l.ekle(kayit(1)) == .eklendi)
    // Asama A: yeni es eskisinin yerini alir (bugunku davranis).
    ok(l.ekle(kayit(2)) == .degistirildi(eski: anahtar(1)))
    #expect(l.esler.map(\.anahtar) == [anahtar(2)] && l.birincil == anahtar(2))
    // Ayni anahtar yeniden eslesirse guncellenir, izinler ve cihazId korunur.
    var k = kayit(2, id: "ID"); k.izinler = ["sms": true]
    l.esler[0] = k
    ok(l.ekle(kayit(2, ad: "Yeni")) == .guncellendi)
    #expect(l.esler[0].ad == "Yeni" && l.esler[0].izin("sms") && l.esler[0].cihazId == "ID")
}

@Test func asamaBdaCokEsVeBirincil() {
    var l = EsListesi()
    ok(l.ekle(kayit(1), sinir: 2) == .eklendi)
    ok(l.ekle(kayit(2), sinir: 2) == .eklendi)
    ok(l.ekle(kayit(3), sinir: 2) == .dolu)
    #expect(l.birincil == anahtar(1))
    l.unut(anahtar(1))
    #expect(l.birincil == anahtar(2))
}

@Test func yeniEsteHassasIzinlerKapali() {
    let k = kayit(1)
    for ad in ["bildirim", "arama", "kisiler", "sms", "dosya", "kamera", "kumanda", "ekran", "komut", "pano"] { #expect(!k.izin(ad)) }
}

@Test func ekleMevcutAnahtardaCihazIdVeUzakAcikKorunur() {
    var l = EsListesi(); var k = kayit(1, id: "ID"); k.uzakAcik = true; l.esler = [k]; l.birincil = anahtar(1)
    ok(l.ekle(kayit(1, ad: "Yeni", id: nil)) == .guncellendi)
    #expect(l.esler[0].cihazId == "ID" && l.esler[0].uzakAcik)
    var bos = EsListesi(); bos.esler = [kayit(2)]; bos.birincil = anahtar(2)
    ok(bos.ekle(kayit(2, id: "Y")) == .guncellendi)
    #expect(bos.esler[0].cihazId == "Y")
}

@Test func sinirBirkenListeBuyukseKayitlarSilinmezYeniEklenmez() {
    var l = liste(3, [1, 2])
    ok(l.ekle(kayit(3), sinir: 1) == .dolu)
    #expect(l.esler.count == 2)
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .gecerli(pin(3)), sinir: 1)
    #expect(s.liste.esler.count == 2)
}

@Test func eskiPinBirincilOlmayanEsiGosterirseBirincilOlur() {
    let l = liste(3, [1, 2], birincil: 1, ayna: 1)
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .gecerli(pin(2)), sinir: 8)
    #expect(s.liste.birincil == anahtar(2) && s.liste.esler.map(\.anahtar) == [anahtar(2)] && s.degisti)
}

@Test func yazimSirasiAynaOnceListeSonra() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    var l = EsListesi(); l.ekle(kayit(1), sinir: 2); l.ekle(kayit(2), sinir: 2); try depo.kaydet(&l)
    let eskiListe = try Data(contentsOf: depo.anaURL)
    l.unut(anahtar(1)); l.unut(anahtar(2)); try depo.kaydet(&l)
    // Kesinti benzetimi: ayna silinmis, liste eski kalmis. Silinen pin dirilmemeli.
    try eskiListe.write(to: depo.anaURL); try eskiListe.write(to: depo.yedekURL)
    #expect(depo.yukle(sinir: 8).liste.esler.map(\.anahtar) == [anahtar(2)])   // birincil (1) dustu, 2 pin yoksa: ayna=1 silindi
}

@Test func panoSimdisizEskiDavranisYalnizSonYazilan() {
    var g = PanoGeriYansima()
    g.yazildi(ozet: "a"); g.yazildi(ozet: "b")
    ok(!g.gonder(ozet: "b"))
    ok(g.gonder(ozet: "a"))     // eski davranis: yalniz son yazilan bastirilir
}

@Test func okunamayanKopyaBozukSayilmazVeHicbirDosyaTasinmaz() throws {
    #expect(EsListesi.uzlastir(ana: .okunamadi, yedek: .yok, eskiPin: .yok).kaynak == .kurtarilamadi)
    let s = EsListesi.uzlastir(ana: .okunamadi, yedek: .gecerli(liste(2, [1])), eskiPin: .gecerli(pin(1)))
    #expect(!s.bozukAna && !s.degisti)
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    try GizliDosya.yaz(Data("{bozuk".utf8), to: depo.anaURL)
    try GizliDosya.yaz(Data("{bozuk".utf8), to: depo.yedekURL)
    #expect(depo.yukle().kaynak == .kurtarilamadi)
    #expect(FileManager.default.fileExists(atPath: depo.anaURL.path) && FileManager.default.fileExists(atPath: depo.yedekURL.path))
    #expect(!FileManager.default.fileExists(atPath: depo.anaURL.appendingPathExtension("bozuk").path))
}

@Test func birincilUnutCokmesindeSilinenEsDirilmez() {
    // Liste [1,2] birincil 1; unut(1): ayna 2'ye yazildi, liste eski kaldi.
    let l = liste(3, [1, 2], birincil: 1, ayna: 1)
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .gecerli(pin(2)), sinir: 8)
    #expect(s.liste.esler.map(\.anahtar) == [anahtar(2)] && s.liste.birincil == anahtar(2))
}

@Test func kural26_3KapisiVeKodPenceresi() {
    var l = EsListesi(); l.ekle(kayit(1), sinir: 2)
    #expect(l.yeniEsKabulEdilir(ekranAcik: true, yerelAg: true, sinir: 2))
    #expect(!l.yeniEsKabulEdilir(ekranAcik: false, yerelAg: true, sinir: 2))
    #expect(!l.yeniEsKabulEdilir(ekranAcik: true, yerelAg: false, sinir: 2))
    #expect(!l.yeniEsKabulEdilir(ekranAcik: true, yerelAg: true, sinir: 1))   // dolu
    var s = EsSlotlari()
    _ = s.opened(1); _ = s.opened(2)
    s.pinliIsaretle(1)
    ok(!s.kodPenceresiAc(1))                         // pinli aday kod penceresi acmaz
    ok(!s.kodPenceresiAc(2, kapasiteVar: false))     // liste dolu
    ok(s.kodPenceresiAc(2))
}

@Test func cihazIdBosKabulEdilmez() {
    var l = EsListesi(); l.ekle(kayit(1))
    ok(l.cihazIdSabitle(anahtar: anahtar(1), cihazId: "") == .yoksayildi)
    ok(l.cihazIdSabitle(anahtar: anahtar(1), cihazId: "  ") == .yoksayildi)
    #expect(l.esler[0].cihazId == nil)
}

@Test func okunamayanKopyadaUzlastirmaYazimUretmez() {
    let l = liste(2, [1])
    let s = EsListesi.uzlastir(ana: .okunamadi, yedek: .gecerli(l), eskiPin: .gecerli(pin(2)), sinir: 8)
    #expect(s.okunamadi && !s.degisti && s.liste.esler.count == 2)   // bellekte uzlasir, yazilmaz
    #expect(!EsListesi.uzlastir(ana: .okunamadi, yedek: .yok, eskiPin: .gecerli(pin(1))).degisti)
}

@Test func aynaSilinemezseKaydetHataVerirListeYazilmaz() throws {
    let d = gecici(); defer { chmod(d.path, 0o700); try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    var l = EsListesi(); l.ekle(kayit(1)); try depo.kaydet(&l)
    let once = try Data(contentsOf: depo.anaURL)
    l.unut(anahtar(1))
    chmod(d.path, 0o500)          // dizinde silme / yazma yok
    #expect(throws: (any Error).self) { try depo.kaydet(&l) }
    chmod(d.path, 0o700)
    #expect(try Data(contentsOf: depo.anaURL) == once)
}

// MARK: Kural 1: eski pinden tasima

@Test func kural1EskiPindenTekKayitliListe() {
    let s = EsListesi.uzlastir(ana: .yok, yedek: .yok, eskiPin: .gecerli(pin(1)), varsayilanIzinler: ["sms": true, "pano": true])
    #expect(s.kaynak == .eskiPin && s.degisti)
    #expect(s.liste.esler.count == 1 && s.liste.esler[0].anahtar == anahtar(1) && s.liste.esler[0].ad == "Tel")
    #expect(s.liste.esler[0].izin("sms") && s.liste.esler[0].izin("pano") && !s.liste.esler[0].izin("kamera"))
    #expect(s.liste.birincil == anahtar(1) && s.liste.esler[0].cihazId == nil)
}

@Test func kural1DosyaTabanliEskiPinSilinmezAynaKalir() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    try GizliDosya.yaz(try JSONEncoder().encode(pin(7)), to: d.appendingPathComponent("paired.json"))
    let depo = EsDeposu(dizin: d)
    let s = depo.yukle(varsayilanIzinler: ["sms": true])
    #expect(s.kaynak == .eskiPin && s.liste.esler.count == 1)
    #expect(FileManager.default.fileExists(atPath: depo.aynaURL.path))
    #expect(FileManager.default.fileExists(atPath: depo.anaURL.path) && FileManager.default.fileExists(atPath: depo.yedekURL.path))
    for u in [depo.anaURL, depo.yedekURL, depo.aynaURL] {
        let izin = try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int
        #expect(izin == 0o600)
    }
    // Ikinci acilis ayni sonucu verir (esler.json artik var).
    let s2 = depo.yukle()
    #expect(s2.kaynak == .ana && s2.liste.esler == s.liste.esler)
}

@Test func bosDepoGercektenEslesmeYok() {
    let s = EsListesi.uzlastir(ana: .yok, yedek: .yok, eskiPin: .yok)
    #expect(s.kaynak == .bos && s.liste.esler.isEmpty && !s.degisti)
}

// MARK: Kural 2: bozuk dosya

@Test func kural2BozukAnaYedeginiKullanir() {
    let y = liste(5, [1])
    let s = EsListesi.uzlastir(ana: .bozuk, yedek: .gecerli(y), eskiPin: .gecerli(pin(1)))
    #expect(s.kaynak == .yedek && s.liste.esler.count == 1 && s.bozukAna && !s.bozukYedek && s.degisti)
}

@Test func kural2IkisiBozuksaEskiPineDuser() {
    let s = EsListesi.uzlastir(ana: .bozuk, yedek: .bozuk, eskiPin: .gecerli(pin(3)))
    #expect(s.kaynak == .eskiPin && s.liste.esler[0].anahtar == anahtar(3) && s.bozukAna && s.bozukYedek)
}

@Test func kural2HepsiBozuksaSessizceYokDenmez() {
    let s = EsListesi.uzlastir(ana: .bozuk, yedek: .yok, eskiPin: .yok)
    #expect(s.kaynak == .kurtarilamadi && !s.degisti)
    #expect(EsListesi.uzlastir(ana: .yok, yedek: .yok, eskiPin: .bozuk).kaynak == .kurtarilamadi)
}

@Test func kural2BuyukNesilKazanir() {
    let a = liste(3, [1]), y = liste(7, [2])
    #expect(EsListesi.uzlastir(ana: .gecerli(a), yedek: .gecerli(y), eskiPin: .gecerli(pin(2))).kaynak == .yedek)
    #expect(EsListesi.uzlastir(ana: .gecerli(y), yedek: .gecerli(a), eskiPin: .gecerli(pin(2))).kaynak == .ana)
}

@Test func kural2KopyaOkumaGecersizVeriyiBozukSayar() {
    #expect(EsKopya.oku(nil) == .yok)
    #expect(EsKopya.oku(Data("{bozuk".utf8)) == .bozuk)
    var yanlisSurum = liste(1, [1]); yanlisSurum.surum = 9
    #expect(EsKopya.oku(veri(yanlisSurum)) == .bozuk)
    var bos = liste(1, [1]); bos.esler[0].anahtar = Data()
    #expect(EsKopya.oku(veri(bos)) == .bozuk)
    #expect(EsKopya.oku(veri(liste(2, [1]))) == .gecerli(liste(2, [1])))
}

@Test func kural2DosyadaBozukOlanBozukAdiylaSaklanir() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    try GizliDosya.yaz(Data("{bozuk".utf8), to: depo.anaURL)
    try GizliDosya.yaz(veri(liste(4, [1])), to: depo.yedekURL)
    try GizliDosya.yaz(try JSONEncoder().encode(pin(1)), to: depo.aynaURL)
    let s = depo.yukle()
    #expect(s.kaynak == .yedek && s.liste.esler.count == 1)
    #expect(FileManager.default.fileExists(atPath: depo.anaURL.appendingPathExtension("bozuk").path))
    // Yedekten iyilesti: ana yeniden gecerli.
    #expect(EsKopya.oku(try Data(contentsOf: depo.anaURL)) != .bozuk)
}

// MARK: Kural 3: eski surume donup yeniden guncelleme

@Test func kural3EskiSurumdeYeniPinEklenir() {
    // Liste A (ayna A); eski surumde pin B yapildi. Asama A: B, A'nin yerini alir.
    let s = EsListesi.uzlastir(ana: .gecerli(liste(2, [1])), yedek: .gecerli(liste(2, [1])), eskiPin: .gecerli(pin(2)))
    #expect(s.liste.esler.map(\.anahtar) == [anahtar(2)] && s.liste.birincil == anahtar(2) && s.degisti)
    // Asama B: ikisi de kalir, birincil degismez.
    let b = EsListesi.uzlastir(ana: .gecerli(liste(2, [1])), yedek: .gecerli(liste(2, [1])), eskiPin: .gecerli(pin(2)), sinir: 8)
    #expect(b.liste.esler.map(\.anahtar) == [anahtar(1), anahtar(2)] && b.liste.birincil == anahtar(1))
}

@Test func kural3EskiPinYoksaAynaVarsaEsDuser() {
    let l = liste(4, [1, 2], birincil: 1, ayna: 1)
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .yok, sinir: 8)
    #expect(s.liste.esler.map(\.anahtar) == [anahtar(2)] && s.liste.birincil == anahtar(2))
}

@Test func kural3AynaYoksaEskiPinOlmamasiHicbirSeySilmez() {
    var l = liste(4, [1]); l.aynaAnahtar = nil
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .yok)
    #expect(s.liste.esler.count == 1)
}

@Test func kural3BozukPinDosyasiHicbirSeySilmez() {
    let l = liste(4, [1])
    let s = EsListesi.uzlastir(ana: .gecerli(l), yedek: .gecerli(l), eskiPin: .bozuk)
    #expect(s.liste.esler.count == 1)
}

@Test func kural3GidisDonusDosyada() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    var l = EsListesi(); l.ekle(kayit(1)); try depo.kaydet(&l)
    // Eski surum aynada pini degistirir, sonra yeni surum acilir.
    try GizliDosya.yaz(try JSONEncoder().encode(pin(2)), to: depo.aynaURL)
    #expect(depo.yukle().liste.esler.map(\.anahtar) == [anahtar(2)])
    // Eski surum pini siler (unut): liste de bosalir.
    try FileManager.default.removeItem(at: depo.aynaURL)
    let s = depo.yukle()
    #expect(s.liste.esler.isEmpty && s.kaynak == .ana)
}

// MARK: Kural 4: unut

@Test func kural4UnutListeYedekVeAynadanBirlikteSiler() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    var l = EsListesi(); l.ekle(kayit(1), sinir: 2); l.ekle(kayit(2), sinir: 2)
    try depo.kaydet(&l)
    ok(l.unut(anahtar(1)))
    try depo.kaydet(&l)
    for u in [depo.anaURL, depo.yedekURL] {
        guard case .gecerli(let k) = EsKopya.oku(try Data(contentsOf: u)) else { Issue.record("gecersiz"); return }
        #expect(k.esler.map(\.anahtar) == [anahtar(2)])
    }
    // Ayna yeni birincile gecti.
    let ayna = try JSONDecoder().decode(EskiPin.self, from: Data(contentsOf: depo.aynaURL))
    #expect(ayna.key == anahtar(2))
    // Hicbir kopyadan dirilmez.
    #expect(depo.yukle(sinir: 8).liste.esler.map(\.anahtar) == [anahtar(2)])
    // Son es de silinince ayna dosyasi kalkar.
    ok(l.unut(anahtar(2)))
    try depo.kaydet(&l)
    #expect(!FileManager.default.fileExists(atPath: depo.aynaURL.path))
    #expect(depo.yukle().kaynak == .ana && depo.yukle().liste.esler.isEmpty)
}

@Test func kural4AnaKaybolsaBileSilinenPinYedektenDirilmez() throws {
    let d = gecici(); defer { try? FileManager.default.removeItem(at: d) }
    let depo = EsDeposu(dizin: d)
    var l = EsListesi(); l.ekle(kayit(1)); try depo.kaydet(&l)
    l.unut(anahtar(1)); try depo.kaydet(&l)
    try FileManager.default.removeItem(at: depo.anaURL)
    let s = depo.yukle()
    #expect(s.liste.esler.isEmpty)
}

// MARK: Kural 5: cihazId

@Test func kural5CihazIdIlkHellodaSabitlenir() {
    var l = EsListesi(); l.ekle(kayit(1), sinir: 2); l.ekle(kayit(2), sinir: 2)
    ok(l.cihazIdSabitle(anahtar: anahtar(1), cihazId: "ABC") == .sabitlendi)
    ok(l.cihazIdSabitle(anahtar: anahtar(1), cihazId: "abc") == .ayni)
    // Sonradan degisirse yok sayilir.
    ok(l.cihazIdSabitle(anahtar: anahtar(1), cihazId: "XYZ") == .yoksayildi)
    #expect(l.kayit(anahtar(1))?.cihazId == "ABC")
    ok(l.cihazIdSabitle(anahtar: anahtar(9), cihazId: "Q") == .bilinmeyenEs)
}

@Test func kural5AyniIdYeniAnahtarlaEskiKayitOnerisi() {
    var l = EsListesi(); l.ekle(kayit(1, id: "ABC"), sinir: 2); l.ekle(kayit(2), sinir: 2)
    // Baska esin id'si: sabitlenmez, eskisi OTOMATIK silinmez, kaldirma onerilir.
    ok(l.cihazIdSabitle(anahtar: anahtar(2), cihazId: "abc") == .eskiKayitOnerisi(eskiAnahtar: anahtar(1)))
    #expect(l.kayit(anahtar(2))?.cihazId == nil && l.esler.count == 2)
}

// MARK: PeerSlots (coklu es)

@Test func esBasinaBirAktifAyniEsinEskisiDuser() {
    var s = EsSlotlari()
    let a = anahtar(1), b = anahtar(2)
    ok(s.opened(1) == .aday); ok(s.promote(1, anahtar: a).replaced == nil)
    ok(s.opened(2) == .aday); ok(s.promote(2, anahtar: b).replaced == nil)
    #expect(s.aktifSayisi == 2 && s.aktifId(a) == 1 && s.aktifId(b) == 2)   // baska esin oturumuna dokunulmaz
    ok(s.opened(3) == .aday)
    let r = s.promote(3, anahtar: a)
    #expect(r.promoted && r.replaced == 1 && s.aktifId(a) == 3 && s.aktifId(b) == 2)
    ok(s.closed(1) == nil)            // eski zaten dusmustu
    ok(s.closed(2) == b && s.aktifId(b) == nil && s.aktifId(a) == 3)
    ok(s.promote(99, anahtar: b).promoted == false)
}

@Test func enFazlaDortAdayPinsizOlanDevralinir() {
    var s = EsSlotlari()
    for i in 1...4 { ok(s.opened(i) == .aday) }
    s.pinliIsaretle(1)
    ok(s.opened(5) == .devral(2))     // 1 pinli: atlanir, en eski pinsiz (2) devralinir
    #expect(s.adaylar == [1, 3, 4, 5])
    s.pinliIsaretle(3); s.pinliIsaretle(4); s.pinliIsaretle(5)
    ok(s.opened(6) == .reddet)        // hepsi pinli: yabanci baglanti yer tutamaz
    #expect(s.adaylar.count == 4)
}

@Test func kodBekleyenAdayDevralinmazTekKodPenceresi() {
    var s = EsSlotlari()
    for i in 1...4 { _ = s.opened(i) }
    ok(s.kodPenceresiAc(1))
    ok(!s.kodPenceresiAc(2))          // ayni anda tek pencere
    ok(s.kodPenceresiAc(1))
    ok(s.opened(5) == .devral(2))     // 1 kod bekliyor: devralinmaz
    #expect(s.kodOnayiGecerli(1) && !s.kodOnayiGecerli(2))   // onay kodun gosterildigi baglantiya bagli
    _ = s.closed(1)
    #expect(s.kodBekleyen == nil && !s.kodOnayiGecerli(1))
    ok(s.kodPenceresiAc(3))
}

@Test func eskiTekSlotSarmalayiciDegismedi() {
    var s = ConnectionSlots()
    ok(s.opened(1) == .aday && s.opened(2) == .reddet)
}

// MARK: Pano halkasi

@Test func panoHalkasiSon16YazilaniTutar() {
    var g = PanoGeriYansima()
    for i in 0..<20 { g.yazildi(ozet: "o\(i)", simdi: 0) }
    #expect(g.yazilanlar.count == 16)
    ok(!g.gonder(ozet: "o19", simdi: 1))   // halkada
    ok(!g.gonder(ozet: "o4", simdi: 1))    // halkanin en eskisi
    ok(g.gonder(ozet: "o3", simdi: 1))     // halkadan dustu: yerel kopya sayilir
}

@Test func panoIkiEstenArtArdaGelenIlkininGecOlayiYayilmaz() {
    var g = PanoGeriYansima()
    let a = PanoMesaj.metin("birinci", ts: 1)!.ozet!, b = PanoMesaj.metin("ikinci", ts: 2)!.ozet!
    g.yazildi(ozet: a, simdi: 10)   // es 1'den geldi, panoya yazildi
    g.yazildi(ozet: b, simdi: 10.2) // es 2'den geldi, panoya yazildi
    ok(!g.gonder(ozet: a, simdi: 10.5))   // ilkinin gec degisim olayi: tek sicrama, geri yayilmaz
    ok(!g.gonder(ozet: b, simdi: 10.6))
}

@Test func panoYazilanOzet60SnSonraSerbest() {
    var g = PanoGeriYansima()
    g.yazildi(ozet: "x", simdi: 100)
    ok(!g.gonder(ozet: "x", simdi: 159))
    ok(g.gonder(ozet: "x", simdi: 161))    // kullanici yeniden kopyaladi
}

@Test func panoMetinOzetiSatirSonuNormallesir() {
    #expect(PanoOzet.metinOzeti("a\r\nb\rc") == PanoOzet.metinOzeti("a\nb\nc"))
    #expect(PanoMesaj.metin("a\r\nb", ts: 1)!.ozet == PanoMesaj.metin("a\nb", ts: 1)!.ozet)
}

// MARK: Uyari durumu cihaz basina

@Test func uyariDurumuCihazBasinaTutulur() {
    var cfg = AlertConfig()
    cfg.rules[AlertKey(.pilDusuk, .telefon)] = AlertRuleConfig(on: true, esik: 20, sureDk: 0)
    var e = AlertEngine(config: cfg)
    let s = Snapshot(ts: 0, battery: BatteryStats(level: 10, charging: false))
    let now = Date()
    let a = e.evaluate(snapshot: s, subject: .telefon, deviceName: "A", now: now, cihaz: "a")
    let b = e.evaluate(snapshot: s, subject: .telefon, deviceName: "B", now: now, cihaz: "b")
    #expect(a.count == 1 && b.count == 1 && a[0].cihaz == "a" && b[0].cihaz == "b")   // A'nin cooldown'u B'yi susturmaz
    #expect(e.evaluate(snapshot: s, subject: .telefon, deviceName: "A", now: now, cihaz: "a").isEmpty)
    #expect(AlertKey(.pilDusuk, .telefon, cihaz: "a").prefix == AlertKey(.pilDusuk, .telefon).prefix)
}

// MARK: PeerSession: esles.unut ve pinli kume

private func hl(_ ad: String, _ platform: String) -> PeerHello { PeerHello(ad: ad, surum: "1", cihazId: ad, platform: platform) }

/// Iki ucu el sikismadan SAS bekleme durumuna kadar yurutur.
private func elSikis(_ mac: inout PeerSession, _ phone: inout PeerSession) -> [PeerSessionEvent] {
    var macEv: [PeerSessionEvent] = []
    _ = mac.start()
    var toMac = phone.start().frames
    while !toMac.isEmpty {
        var toPhone: [Data] = []
        for f in toMac { let o = mac.receive(f); toPhone += o.frames; macEv += o.events }
        toMac = []
        for f in toPhone { toMac += phone.receive(f).frames }
    }
    return macEv
}

private func unutHazir(qrKabul: Bool) throws -> (mac: PeerSession, phone: PeerSession, frame: Data, sasEv: [PeerSessionEvent]) {
    var mac = PeerSession(role: .mac, identity: PeerIdentity(), hello: hl("Mac", "mac"),
                          pinnedPeerKey: qrKabul ? PeerIdentity().publicKey : nil, qrKabul: qrKabul)
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: hl("Pixel", "android"))
    let ev = elSikis(&mac, &phone)
    _ = phone.confirmSAS(accepted: true)     // telefon kurulur (hello cercevesi dusurulur)
    let frame = try phone.send(PeerEnvelope(.eslesUnut))
    return (mac, phone, frame, ev)
}

private func kapandiMi(_ e: [PeerSessionEvent]) -> Bool { e.contains { if case .kapandi = $0 { true } else { false } } }

@Test func unutBekletilirQRZorunluOturumKapanmaz() throws {
    var t = try unutHazir(qrKabul: true)           // yalniz-QR oturum
    let o = t.mac.receive(t.frame)
    #expect(o.events.isEmpty && t.mac.state == .sasBekliyor)   // ne kapanir ne iletilir
    let ping = try t.phone.send(PeerEnvelope(.ping, id: 1))
    let po = t.mac.receive(ping)
    #expect(po.events.contains(.kapandi(.eslesReddedildi)))   // diger ilk mesaj hala kapatir
}

@Test func unutEslesmeTamamlaninca_kurulduDanSonraIletilir() throws {
    var t = try unutHazir(qrKabul: false)          // SAS akisi
    #expect(t.mac.receive(t.frame).events.isEmpty)
    let o = t.mac.confirmSAS(accepted: true)
    let ks = o.events.firstIndex { if case .kuruldu = $0 { true } else { false } }
    let us = o.events.firstIndex(of: .mesaj(PeerEnvelope(.eslesUnut)))
    #expect(ks != nil && us != nil && ks! < us!)
}

@Test func unutEslesmeReddedilirseHicIletilmez() throws {
    var t = try unutHazir(qrKabul: false)
    _ = t.mac.receive(t.frame)
    let o = t.mac.confirmSAS(accepted: false)
    #expect(kapandiMi(o.events) && !o.events.contains(.mesaj(PeerEnvelope(.eslesUnut))))
    #expect(t.mac.state == .kapali)
}

@Test func unutKuruluOturumdaHemenIletilir() throws {
    let macId = PeerIdentity(), b = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: macId, hello: hl("Mac", "mac"), pinliKume: [b.publicKey])
    var phone = PeerSession(role: .telefon, identity: b, hello: hl("B", "android"), pinnedPeerKey: macId.publicKey)
    _ = elSikis(&mac, &phone)
    #expect(mac.state == .kurulu)
    #expect(mac.receive(try phone.send(PeerEnvelope(.eslesUnut))).events == [.mesaj(PeerEnvelope(.eslesUnut))])
}

private func sasVar(_ e: [PeerSessionEvent]) -> Bool { e.contains { if case .sasGerekli = $0 { true } else { false } } }

@Test func pinliKumedekiEsDogrudanKurulur() {
    let macId = PeerIdentity(), a = PeerIdentity(), b = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: macId, hello: hl("Mac", "mac"), pinliKume: [a.publicKey, b.publicKey])
    var phone = PeerSession(role: .telefon, identity: b, hello: hl("B", "android"), pinnedPeerKey: macId.publicKey)
    let ev = elSikis(&mac, &phone)
    #expect(mac.state == .kurulu && phone.state == .kurulu && mac.pinliEslesti && !sasVar(ev))
    #expect(ev.contains { if case .kuruldu(let k, _) = $0 { k == b.publicKey } else { false } })
}

@Test func pinliKumeDisindakiYabanciYeniEsKabulsuzReddedilir() {
    let macId = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: macId, hello: hl("Mac", "mac"), pinliKume: [PeerIdentity().publicKey])
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: hl("Yabanci", "android"))
    let ev = elSikis(&mac, &phone)
    #expect(ev.contains(.kapandi(.anahtarUyusmuyor)) && !sasVar(ev) && mac.state == .kapali)
}

@Test func yeniEsKabulAcikkenYabanciKodAkisinaGirer() {
    var mac = PeerSession(role: .mac, identity: PeerIdentity(), hello: hl("Mac", "mac"),
                          pinliKume: [PeerIdentity().publicKey], yeniEsKabul: true)
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: hl("Yeni", "android"))
    let ev = elSikis(&mac, &phone)
    #expect(sasVar(ev) && mac.state == .sasBekliyor && !mac.pinliEslesti)
}
