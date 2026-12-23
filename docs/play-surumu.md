# Nabız Android: Tam ve Play sürümleri

İki ürün çeşidi (`dagitim` boyutu, `android/app/build.gradle.kts`). Tek bayrak `BuildConfig.TAM`, kodda `Surum.kt` üzerinden okunur. Özellik kodu silinmez; Play'de arayüzden gizlenir, izinler `android/app/src/play/AndroidManifest.xml` ile manifestten çıkarılır.

| | Tam | Play |
|---|---|---|
| applicationId | `com.nabiz.android` (DEĞİŞMEZ; GitHub/Obtainium kullanıcıları güncellemeyi sürdürür) | `com.nabiz.android.play` |
| Dağıtım | GitHub Releases, Obtainium, F-Droid | Google Play |
| Hakkında etiketi | "Sürüm: Tam" | "Sürüm: Play" |
| Harici indirme/güncelleme bağlantısı | var | YOK |

## Özellik matrisi

| Özellik | Tam | Play | Not |
|---|---|---|---|
| CPU/RAM/disk/pil/ağ, Mac kartı (Live Update), eşleşme, bulut/uzak oda | var | var | |
| Aktar (Quick Share, LocalSend, tarayıcı), pano, medya | var | var | Fotoğraf seçimi Photo Picker / MediaStore |
| Belge tarama, kamera, konum (yalnız ön planda) | var | var | |
| Bildirimleri Mac ile paylaş | var | var | Bildirim erişimi; Play politika formunda gerekçe gerekir |
| SMS okuma/gönderme (READ/SEND/RECEIVE_SMS) | var | YOK | Manifestten çıkar, alıcı kaldırılır |
| Arama geçmişi (READ_CALL_LOG) | var | YOK | |
| Tüm dosyalara göz atma (MANAGE_EXTERNAL_STORAGE) | var | YOK | |
| Baloncuk (SYSTEM_ALERT_WINDOW) | var | YOK | |
| "Telefonu bul" tam ekran (USE_FULL_SCREEN_INTENT) | var | YOK | Bildirim ve ses kalır |
| Toplu fotoğraf yedekleme | var | YOK | |
| Arka plan konumu | yok | yok | Hiçbir sürümde istenmez |

Play'de de duran ve ayrıca gerekçe isteyebilecek izinler: `CALL_PHONE`, `ANSWER_PHONE_CALLS`, `READ_PHONE_STATE`, `READ_CONTACTS`, bildirim dinleyici, cihaz yöneticisi (yalnız ekranı kilitle). Play İzin Bildirimi formu Nabız'ın varsayılan arama/SMS uygulaması olmadığını sorabilir; reddedilirse bu izinler de Play sürümünden çıkarılmalı (`src/play/AndroidManifest.xml` + `Surum.kt`).

## Play Veri güvenliği formu için veri akışı

Üçüncü taraf analiz, reklam veya çökme raporu SDK'sı yok. Nabız sunucusunda hesap ve veri tabanı yok.

- Cihaz durumu (CPU, RAM, disk, pil, ağ, cihaz adı, model, IP): Mac ile telefon arasında, yerel ağda, uygulama içi şifreli kanalda. Bulut/uzak oda açıksa Cloudflare üzerinden uçtan uca şifreli bayt akar (Cloudflare IP ve oda kimliğini görür, içerik saklanmaz).
- Telefon bildirimleri, kişiler, arama bilgisi: yalnız "Mac ile paylaş" anahtarı açıkken (varsayılan KAPALI) telefondan eşleşmiş Mac'e gider; Mac diske yazmaz.
- Konum, kamera, belge tarama, pano, dosyalar: yalnız eşleşmiş Mac'e, kullanıcı etkinleştirince.
- AI limitleri (yalnız Mac): kullanıcının kendi oturum belirteciyle Anthropic/OpenAI/Cursor API'lerine.
- Yerel depolama: eşleşme anahtarı Android Keystore'da; ayarlar ve geçici aktarım parçaları cihazda.

Form yanıt önerisi: "Veri toplanıyor mu" = Hayır (geliştiriciye veya Nabız sunucusuna gitmez). "Üçüncü taraflarla paylaşım" = Hayır (yalnız kullanıcının kendi eşleşmiş cihazı). "Aktarımda şifreleme" = Evet. "Silme isteği" = hesap yok; veri yalnız cihazlarda, kaldırmada silinir. Gizlilik politikası sayfası (site) Play için zorunlu ve henüz yayında değil.

## Derleme

```
cd android
./gradlew assemblePlayRelease assembleTamRelease
./gradlew bundlePlayRelease        # AAB: app/build/outputs/bundle/playRelease/
./gradlew testTamDebugUnitTest testPlayDebugUnitTest
```

Release imzası `android/keystore.properties` (storeFile, storePassword, keyAlias, keyPassword) ile yapılır; dosya yoksa debug anahtarıyla derlenir (CI). Sürüm numarası kökteki `VERSION` dosyasından (satır 1 sürüm, satır 2 build no) gelir.

## Play Console'a yükleme (kullanıcı kendisi yapar)

1. Play Console'da yeni uygulama: ad "Nabız", dil Türkçe (varsayılan), uygulama türü, ücretsiz.
2. Play App Signing'i aç. Yükleme anahtarı olarak `keystore.properties` ile imzalı AAB'yi yükle (anahtarı yedeklemek için aşağıya bak).
3. `./gradlew bundlePlayRelease` çıktısını Üretim ya da Dahili test kanalına yükle.
4. Ana sayfa bilgileri: kısa/uzun açıklama, ekran görüntüleri, 512 px simge, 1024x500 görsel.
5. Veri güvenliği formunu yukarıdaki akışa göre doldur; gizlilik politikası URL'sini ekle.
6. Uygulama içeriği: İzin bildirimleri (bildirim dinleyici, arama/kişi izinleri için gerekçe), hedef kitle, reklam yok, hassas izin beyanları.
7. Hedef API 36 (targetSdk) gereksinimi karşılanıyor; ön plan servisi türleri için beyan formunu doldur (`connectedDevice`, `dataSync`, `camera`).
8. İncelemeye gönder. İlk sürümde yeni hesaplar için kapalı test (12 test kullanıcı / 14 gün) şartı sorulabilir.

## Release anahtarı yedeği

`keystore.properties` ve `*.jks` repoda yoktur ve girmemelidir (`.gitignore`). Anahtar kaybolursa `tam` sürümü (GitHub/Obtainium) güncellenemez olur: aynı anahtarla imzalanmayan APK mevcut kurulumun üstüne yüklenmez.

- `.jks` dosyasını ve `keystore.properties` içeriğini (parolalar dahil) parola yöneticisine ya da şifreli bir diske kopyala; en az iki ayrı yerde sakla (biri çevrimdışı).
- Parolayı dosyanın yanında düz metin bırakma; yedeği aç/kapat sınaması yılda bir yap (`keytool -list -keystore <dosya>`).
- Play App Signing açıkken Play kendi imza anahtarını tutar; yine de yükleme anahtarını yedekle (kaybolursa Play destekten sıfırlatılır).
