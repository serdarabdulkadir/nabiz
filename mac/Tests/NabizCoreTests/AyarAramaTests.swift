import Testing
@testable import NabizCore

private let girdiler = [
    AyarGirdisi(id: "pano", sayfa: "Günlük kolaylıklar", baslik: "Ortak pano", aciklama: "Kopyalanan metin telefonla paylaşılır."),
    AyarGirdisi(id: "giris", sayfa: "Genel", baslik: "Girişte başlat", aciklama: "Mac açılınca Nabız başlar."),
    AyarGirdisi(id: "ekran", sayfa: "Mac telefonda", baslik: "Telefondan Mac ekranını görme", aciklama: "Ekran Kaydı izni gerekir.",
                kelimeler: ["screen"]),
    AyarGirdisi(id: "ss", sayfa: "Günlük kolaylıklar", baslik: "Ekran görüntülerini gönder", aciklama: "Yeni ekran görüntüleri telefona gider."),
]

@Test func normalizeTurkceHarfleriDuzler() {
    #expect(AyarArama.normalize("  İZİN  Işık ŞĞÜÖÇ ") == "izin isik sguoc")
    #expect(AyarArama.normalize("Girişte") == AyarArama.normalize("GIRISTE"))
}

@Test func bosSorguBosListe() {
    #expect(AyarArama.suz(girdiler, sorgu: "   ").isEmpty)
}

@Test func aksansizVeBuyukHarfleBulur() {
    #expect(AyarArama.suz(girdiler, sorgu: "GIRISTE").map(\.id) == ["giris"])
    #expect(AyarArama.suz(girdiler, sorgu: "paylasilir").map(\.id) == ["pano"])
}

@Test func tumKelimelerGecmeli() {
    #expect(AyarArama.suz(girdiler, sorgu: "ekran izni").map(\.id) == ["ekran"])
    #expect(AyarArama.suz(girdiler, sorgu: "pano izni").isEmpty)
}

@Test func sayfaVeAnahtarKelimeIleBulur() {
    #expect(AyarArama.suz(girdiler, sorgu: "genel").map(\.id) == ["giris"])
    #expect(AyarArama.suz(girdiler, sorgu: "screen").map(\.id) == ["ekran"])
}

@Test func adlaBaslayanOnce() {
    // "ekran" iki adda geciyor; adi "Ekran" ile baslayan once, sonra adinda gecen.
    #expect(AyarArama.suz(girdiler, sorgu: "ekran").map(\.id) == ["ss", "ekran"])
}

@Test func sayfalarIlkGorulmeSirasiyla() {
    let s = AyarArama.suz(girdiler, sorgu: "telefon")
    // Siralama: "Telefondan..." adla basliyor (once), sonra pano ve ss verilen sirayla.
    #expect(s.map(\.id) == ["ekran", "pano", "ss"])
    #expect(AyarArama.sayfalar(s) == ["Mac telefonda", "Günlük kolaylıklar"])
}
