# F-Droid notları

Durum: ana F-Droid deposuna şu an uygun değil.

Engeller (`android/gradle/libs.versions.toml`):
- `com.google.android.gms:play-services-mlkit-document-scanner` (belge tarama): kapalı kaynak, Google Play Services.
- `com.google.android.gms:play-services-location` (konum): aynı sebep.

F-Droid kapalı kaynak bağımlılıkları (Anti-Feature NonFreeDep) kabul etmez; ana depoya girmek için bunlar olmamalı.

## Öneri: `fdroid` flavor'ı (GMS'siz)
1. `app/build.gradle.kts` içinde `flavorDimensions += "dist"`; `play` ve `fdroid` flavor'ları.
2. GMS bağımlılıklarını yalnız `playImplementation` ile ekle.
3. `src/play` ve `src/fdroid` altında aynı arayüzü uygulayan iki sınıf:
   - Konum: `fdroid` tarafında `LocationManager` (GPS/Network provider).
   - Belge tarama: `fdroid` tarafında özelliği gizle ya da kamera + kenar bulma (OpenCV yerine basit kırpma).
4. `fdroid` flavor'ında GMS kalmadığını `./gradlew :app:dependencies` ile doğrula.
5. Metadata hazır: `android/fastlane/metadata/android/`. F-Droid için `fdroiddata` deposuna `com.nabiz.android.yml` MR'ı gerekir (Build: `gradle=fdroid`, `subdir=android`).

Bu arada: GitHub release APK + Obtainium (`https://github.com/serdarabdulkadir/nabiz`) çalışır; IzzyOnDroid de aynı APK'dan çekebilir ama GMS bağımlılıkları orada da işaretlenir.
