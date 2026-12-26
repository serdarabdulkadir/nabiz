import org.jetbrains.compose.desktop.application.dsl.TargetFormat

// Nabiz masaustu (Windows + Linux), Compose Multiplatform Desktop/JVM.
// Android'in saf Kotlin kanal kodu (android.* bagimliligi olmayan peer dosyalari) KOPYALANMADAN
// asagidaki include listesiyle dogrudan derlenir; android/ projesine dokunulmaz.
plugins {
    kotlin("jvm") version "2.1.21"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.21"
    id("org.jetbrains.compose") version "1.8.2"
}

group = "com.nabiz"
version = "0.19.0"

kotlin { jvmToolchain(17) }

val androidSrc = "../android/app/src/main/kotlin"
val androidTest = "../android/app/src/test/kotlin"
val ortakPeer = listOf(
    "PeerCrypto", "PeerFraming", "PeerJson", "PeerMessage", "PeerSession",
    "DalgaMessages", "Dalga3Messages", "Dalga3bMessages", "KameraCrypto",
    "AktarCrypto", "AktarFraming", "AktarMessage", "AktarReceiver", "AktarSender",
    "FrameTransport", "UzakOda", "RttTracker", "ReconnectBackoff", "RemoteAddress", "PhoneHost", "EslesQr", "CihazSirasi", "EsListesi",
).map { "com/nabiz/android/peer/$it.kt" } +
    // Ceviri: EslesQr gibi ortak dosyalar t() kullanir (saf Kotlin, android.* yok).
    listOf("com/nabiz/android/dil/Ceviri.kt", "com/nabiz/android/dil/EnMetin.kt")
val ortakTest = listOf(
    "AktarTest", "DalgaMessageTest", "FixtureTest", "KolayMessageTest", "PeerCryptoTest", "PeerFramingTest",
    "PeerMessageTest", "PeerSessionTest", "PeerSessionV2Test", "ReconnectBackoffTest", "RelayStreamTest", "RttTrackerTest", "UzakOdaTest", "EsListesiTest", "PeerSessionCokluTest",
).map { "com/nabiz/android/peer/$it.kt" }

sourceSets {
    main {
        kotlin.srcDir(androidSrc)
        // Desen her kok dizine ayri uygulanir: masaustu kodu com/nabiz/desktop altinda, Android'den yalniz saf dosyalar.
        kotlin.include("com/nabiz/desktop/**")
        kotlin.include(ortakPeer)
        // Kaynaklar da kopyalanmaz: Manrope (Android res/font) ve uygulama simgesi (assets/logo).
        resources.srcDir("../android/app/src/main/res/font")
        resources.srcDir("../assets/logo/AppIcon.iconset")
        resources.include("manrope.ttf", "icon_32x32.png", "icon_128x128@2x.png")
    }
    test {
        kotlin.srcDir(androidTest)
        kotlin.include("com/nabiz/desktop/**")
        kotlin.include(ortakTest)
    }
}

dependencies {
    implementation(compose.desktop.currentOs)
    implementation(compose.material3)
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-swing:1.10.2")
    // Sistem olcumleri (MIT).
    implementation("com.github.oshi:oshi-core:6.12.0")
    // mDNS / Bonjour yayini _nabiz._tcp (Apache-2.0).
    implementation("org.jmdns:jmdns:3.6.5")
    implementation("org.slf4j:slf4j-nop:2.0.17")
    testImplementation("junit:junit:4.13.2")
}

tasks.test { useJUnit() }

compose.desktop {
    application {
        mainClass = "com.nabiz.desktop.MainKt"
        nativeDistributions {
            // Paket yalniz hedef isletim sisteminde uretilir (Compose, AppImage'i baska OS'ta yapilandirmada reddeder).
            val os = System.getProperty("os.name").lowercase()
            when {
                os.contains("win") -> targetFormats(TargetFormat.Msi, TargetFormat.Exe)
                os.contains("linux") -> targetFormats(TargetFormat.Deb, TargetFormat.AppImage)
                else -> targetFormats(TargetFormat.Dmg) // Mac'te yalniz gelistirme; Nabiz Mac uygulamasi mac/ altinda.
            }
            packageName = "Nabiz"
            // DMG surumu MAJOR > 0 ister (Mac'te yalniz gelistirme); digerleri gercek surumu tasir ki sonraki MSI ustune kurulabilsin.
            packageVersion = if (os.contains("mac")) "1.0.0" else project.version.toString()
            description = "Nabiz: bilgisayar ve telefon durumu"
            vendor = "Nabiz"
            modules("java.naming", "jdk.crypto.ec", "java.management")
            windows {
                iconFile.set(project.file("nabiz.ico"))
                menuGroup = "Nabiz"
                shortcut = true
                perUserInstall = true // Yonetici izni istemez.
                upgradeUuid = "6a0f3c8e-2b51-4d1e-9a77-5f0c1d2e8b40"
            }
            linux {
                packageName = "nabiz"
                debMaintainer = "nabiz@localhost"
                menuGroup = "Utility"
            }
        }
    }
}
