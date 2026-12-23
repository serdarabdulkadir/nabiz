import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    testOptions {
        // Birim testlerinde android.* cagrilari varsayilan degerle donsun.
        unitTests.isReturnDefaultValues = true
    }
    namespace = "com.nabiz.android"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.nabiz.android"
        minSdk = 26
        targetSdk = 36
        // Kokteki VERSION dosyasi: satir 1 versionName, satir 2 versionCode.
        val surumSatirlari = rootProject.file("../VERSION").readLines().map { it.trim() }.filter { it.isNotEmpty() }
        versionName = surumSatirlari[0]
        versionCode = surumSatirlari[1].toInt()
    }

    // tam: yan yukleme (GitHub) surumu, tum ozellikler. play: Google Play surumu, kisitli izinler.
    flavorDimensions += "dagitim"
    productFlavors {
        create("tam") {
            dimension = "dagitim"
            buildConfigField("boolean", "TAM", "true")
        }
        create("play") {
            dimension = "dagitim"
            applicationIdSuffix = ".play"
            buildConfigField("boolean", "TAM", "false")
        }
    }

    // android/keystore.properties (storeFile, storePassword, keyAlias, keyPassword) varsa release ondan imzalanir; yoksa debug anahtari (CI kirilmasin).
    val keystoreProps = Properties().apply {
        val f = rootProject.file("keystore.properties")
        if (f.isFile) f.inputStream().use { load(it) }
    }
    val releaseSigning = if (keystoreProps.getProperty("storeFile") != null) {
        signingConfigs.create("release") {
            storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
            storePassword = keystoreProps.getProperty("storePassword")
            keyAlias = keystoreProps.getProperty("keyAlias")
            keyPassword = keystoreProps.getProperty("keyPassword")
        }
    } else signingConfigs.getByName("debug")

    buildTypes {
        release {
            signingConfig = releaseSigning
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    sourceSets {
        getByName("main").java.srcDir("src/main/kotlin")
        getByName("test").java.srcDir("src/test/kotlin")
    }
}

dependencies {
    val bom = platform(libs.androidx.compose.bom)
    implementation(bom)
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.kotlinx.coroutines.android)
    // Uzak oda / bulut oda: role WebSocket istemcisi ve QR uretimi (bolum 16-17).
    implementation(libs.okhttp)
    implementation(libs.zxing.core)
    implementation(libs.androidx.work.runtime.ktx)
    // Bolum 22.2: belge tarama (Google ML Kit Document Scanner, GMS uzerinden; GMS yoksa "desteklenmiyor").
    implementation(libs.mlkit.document.scanner)
    // Bolum 24.1: Mac QR'ini okuma (Google code scanner, kamera izni gerekmez; GMS yoksa ZXing ile kendi tarayici).
    implementation(libs.play.services.code.scanner)
    // Bolum 23.4: tek seferlik guncel konum (FusedLocation; arka plan konumu yok).
    implementation(libs.play.services.location)
    // Bolum 23.5: ana ekran widget'i (Jetpack Glance).
    implementation(libs.androidx.glance.appwidget)
    implementation(libs.androidx.glance.material3)
    debugImplementation(libs.androidx.compose.ui.tooling)
    testImplementation(libs.junit)
}
