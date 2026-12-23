# Çeviri (Türkçe + İngilizce)

Kaynak dil Türkçedir, kodda durur. İngilizce karşılıklar tek tabloda tutulur. Cihaz dili Türkçe ise Türkçe, **başka her dilde İngilizce** gösterilir. Kullanıcı Ayarlar'dan Sistem / Türkçe / English seçebilir.

## Mac
- Yöntem: Apple'ın yerleşik düzeni, anahtar = Türkçe metin. `Text("…")`, `Button("…")`, `Label("…", …)`, `.help("…")` düz metinle zaten çevrilir. `String` dönen / `String` alan her yerde `String(localized: "…")`.
- Dosyalar: `mac/Resources/en.lproj/Localizable.strings` (tüm karşılıklar), `mac/Resources/tr.lproj/Localizable.strings` (boş olabilir), ikisinde de `InfoPlist.strings` (izin metinleri) ve `ServicesMenu.strings`. `scripts/paketle.sh` bunları `Contents/Resources` altına kopyalar.
- `Info.plist`: `CFBundleDevelopmentRegion` = `en`, `CFBundleLocalizations` = `en`, `tr`.
- Denetim: `mac/scripts/ceviri-denetle.sh`. Derleyicinin çıkardığı anahtarları (`-emit-localized-strings`) `en.lproj` ile karşılaştırır; eksik, fazla ya da yer tutucusu uyuşmayan anahtarda hata verir.
- `NabizCore` de `String(localized:)` kullanır (paket = ana uygulama). Testlerde tablo olmadığı için Türkçe döner; mevcut testler değişmez.

## Android
- Kod içi metin: `t("Türkçe metin")`, değişkenli: `t("%1\$s kaldı", sure)`. Uygulama: `dil/Ceviri.kt` (saf Kotlin, `android.*` yok). İngilizce tablo: `dil/EnMetin.kt`.
- `Ceviri.dil` varsayılanı `tr` (JVM testleri değişmesin); `NabizApp.onCreate` ve `onConfigurationChanged` içinde ayarlanır.
- Sistem tarafından okunan metinler (manifest `label`, widget ve cihaz yöneticisi açıklaması, kısayol) `res/values/strings.xml` (İngilizce) ve `res/values-tr/strings.xml`.
- Uygulama dili: Android 13+ `LocaleManager` + `res/xml/locales_config.xml`; öncesinde kendi ayarımız + `recreate()`.
- **Donma tuzağı:** `enum` kurucusu, üst düzey `val`, `object` alanı ve `companion` sabiti içinde `t()` ÇAĞRILMAZ (dil değişince eski kalır). Ham Türkçe saklanır, okunduğu yerde (getter ya da arayüz) çevrilir.
- `desktop/` Android'in `peer/` dosyalarını paylaşır: `dil/` dosyaları da onun `include` listesindedir.
- Denetim: JVM testi `CeviriTest`: kaynakta `t("…")` ile kullanılan her anahtar tabloda var, yer tutucular eşleşiyor, `t()` dışında kalan Türkçe metin yok (gerekçeli istisna listesi hariç).

## Çevrilmeyenler
Protokol değerleri, JSON alanları, tercih anahtarları, bildirim kanalı kimlikleri, günlük (log) satırları, dosya / klasör adları (`Nabız` klasörü, geçmişle uyum), arama için normalleştirme tabloları, regex'ler. Karşı cihaza gönderilen ve orada **karşılaştırılan** metin değişmez; yalnız gösterilen metin gönderenin dilinde gider.

## Biçim
Tarih, saat, ondalık ayracı ve yüzde seçili dile göre: Türkçe `%45`, `1,5`; İngilizce `45%`, `1.5`. Kodda sabit `tr` yerel ayarı kalmaz (arama normalleştirmesi hariç: Türkçe i/ı kuralı orada gerekli).

## İngilizce üslup
Kısa, sade, ikinci tekil kişi. Cümle düzeni (sentence case). Ünlem ve pazarlama dili yok. Çoğul için `1 file` / `3 files` ayrımı yapılır.

| Türkçe | English |
|---|---|
| Nabız | Nabız (marka, değişmez) |
| Aktar (sekme / özellik) | Transfer |
| Bu Mac / Telefon | This Mac / Phone |
| Ayarlar | Settings |
| Eşleştir / Eşleşme | Pair / Pairing |
| Eşleşmeyi unut | Unpair |
| Uzak oda | Remote access |
| Bulut oda | Web transfer |
| Pano | Clipboard |
| Kumanda | Remote control |
| Bellek | Memory |
| Depolama | Storage |
| Bellek baskısı | Memory pressure |
| Pil sağlığı | Battery health |
| Uyut / Uyandır | Sleep / Wake |
| Kilitle | Lock |
| Telefonu bul | Find my phone |
| Mac ile paylaş | Share with Mac |
| Günlük kolaylıklar | Everyday shortcuts |
| Belge tara | Scan document |
| Uyarılar | Alerts |
| Onayla / Reddet | Confirm / Decline |
| Gönder / Gönderme | Send / Don't send |
| Uzak masaüstü | Remote desktop |
| Şarj sınırı | Charge limit |
