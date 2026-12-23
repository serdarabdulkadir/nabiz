package com.nabiz.android

/**
 * Dagitim surumu: `tam` (yan yukleme, GitHub) ya da `play` (Google Play, kisitli izinler).
 * Play'de SMS, arama gecmisi, tum dosyalara erisim, baloncuk (overlay), tam ekran "telefonu bul" ve toplu foto yedekleme kapali;
 * bu izinler play manifestinden de cikarilir (`src/play/AndroidManifest.xml`). Docs: docs/play-surumu.md.
 */
object Surum {
    val tam: Boolean = BuildConfig.TAM
    val play: Boolean = !BuildConfig.TAM

    val etiket: String = if (BuildConfig.TAM) "Tam" else "Play"

    val smsVar: Boolean = BuildConfig.TAM
    val aramaGecmisiVar: Boolean = BuildConfig.TAM
    val dosyalarVar: Boolean = BuildConfig.TAM
    val baloncukVar: Boolean = BuildConfig.TAM
    val tamEkranBulVar: Boolean = BuildConfig.TAM
    val topluYedekVar: Boolean = BuildConfig.TAM
    /**
     * READ_MEDIA_IMAGES / READ_MEDIA_VIDEO (ve READ_EXTERNAL_STORAGE) yalniz tam surumde: Play politikasi bu izinleri kisitlar.
     * Play'de fotograf / video secimi sistem Photo Picker'a duser, "ekran goruntusu gonder" (galeri izlemesi) gizlenir.
     */
    val medyaIzniVar: Boolean = BuildConfig.TAM
    /** Harici indirme / guncelleme baglantisi (GitHub). */
    val disGuncellemeVar: Boolean = BuildConfig.TAM

    /** Play'de manifestte olmayan izinleri istek listesinden at (izin diyaloğu hepsini ister; eksik izin "verildi" sayilmaz). */
    fun izinler(liste: Array<String>): Array<String> =
        if (tam) liste else liste.filter { it !in PLAY_YASAK }.toTypedArray()

    private val PLAY_YASAK = setOf(
        "android.permission.READ_SMS", "android.permission.SEND_SMS", "android.permission.RECEIVE_SMS",
        "android.permission.READ_CALL_LOG",
    )
}
