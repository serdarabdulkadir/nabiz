package com.nabiz.android.kolay

import java.security.MessageDigest

// docs/protokol.md bolum 18: saf (Android'siz) kurallar; JVM birim testli.

/** 18.2: link dogrulama ve metinden URL ayiklama. */
object UrlKurallari {
    const val MAX_UZUNLUK = 4096
    private val sema = Regex("^https?://[^\\s/?#]+", RegexOption.IGNORE_CASE)
    private val bul = Regex("https?://\\S+", RegexOption.IGNORE_CASE)
    private const val SONDAKI_ISARETLER = ".,;:!?)]}>\"'"

    /** Yalniz http/https, bos olmayan sunucu adi, bosluk/kontrol karakteri yok, en cok 4096 karakter. */
    fun gecerli(url: String): Boolean {
        if (url.isEmpty() || url.length > MAX_UZUNLUK) return false
        if (url.any { it.isWhitespace() || it.isISOControl() }) return false
        val m = sema.find(url) ?: return false
        val host = m.value.substringAfter("://").substringAfterLast('@')
        return host.isNotEmpty() && !host.startsWith(":")
    }

    /** Metindeki ilk gecerli http/https adresi (cumle sonu noktalama kirpilir); yoksa null. */
    fun ayikla(metin: String): String? {
        for (m in bul.findAll(metin)) {
            val aday = m.value.trimEnd { it in SONDAKI_ISARETLER }
            if (gecerli(aday)) return aday
        }
        return null
    }
}

/** 18.1: ortak pano gonderim karari. */
object PanoKurallari {
    const val MAX_METIN_BAYT = 1024 * 1024
    const val MAX_RESIM_BAYT = 700 * 1024

    enum class Karar { GONDER, KAPALI, HASSAS, BOS, BUYUK, AYNI }

    /** `sonOzet`: en son yazilan/gonderilen icerigin ozeti (geri yollamayi onler). */
    fun metinKarar(acik: Boolean, hassas: Boolean, metin: String?, sonOzet: String?): Karar = when {
        !acik -> Karar.KAPALI
        hassas -> Karar.HASSAS
        metin.isNullOrEmpty() -> Karar.BOS
        metin.toByteArray(Charsets.UTF_8).size > MAX_METIN_BAYT -> Karar.BUYUK
        sonOzet != null && ozet(metin.toByteArray(Charsets.UTF_8)) == sonOzet -> Karar.AYNI
        else -> Karar.GONDER
    }

    fun resimKarar(acik: Boolean, hassas: Boolean, hamBayt: Int): Karar = when {
        !acik -> Karar.KAPALI
        hassas -> Karar.HASSAS
        hamBayt <= 0 -> Karar.BOS
        hamBayt > MAX_RESIM_BAYT -> Karar.BUYUK
        else -> Karar.GONDER
    }

    /** SHA-256 hex. */
    fun ozet(b: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it.toInt() and 0xFF) }
}

/** 18.3: ekran goruntusu yol kalibi. */
object EkranYolu {
    /** `relativePath` (API 29+, or. "Pictures/Screenshots/") ya da eski `data` yolu "Screenshots" klasorundeyse true. */
    fun ekranGoruntusu(relativePath: String?, data: String? = null): Boolean {
        fun icerir(p: String?) = p != null && p.split('/', '\\').any { it.equals("Screenshots", ignoreCase = true) }
        return icerir(relativePath) || icerir(data)
    }
}

/** 18.5: `medya.komut` eylemi -> islem. */
enum class MedyaIslem { OYNAT, DURAKLAT, SONRAKI, ONCEKI, SES_ARTIR, SES_AZALT, SESSIZ }

object MedyaKomutlari {
    /** Bilinmeyen eylem null. `degistir`: calarken duraklat, durmusken oynat. */
    fun esle(eylem: String, caliyor: Boolean): MedyaIslem? = when (eylem) {
        "oynat" -> MedyaIslem.OYNAT
        "duraklat" -> MedyaIslem.DURAKLAT
        "degistir" -> if (caliyor) MedyaIslem.DURAKLAT else MedyaIslem.OYNAT
        "sonraki" -> MedyaIslem.SONRAKI
        "onceki" -> MedyaIslem.ONCEKI
        "ses+" -> MedyaIslem.SES_ARTIR
        "ses-" -> MedyaIslem.SES_AZALT
        "sessiz" -> MedyaIslem.SESSIZ
        else -> null
    }

    /** Mac medya kumanda satiri (Mac sekmesi) eylemleri. */
    val MAC_EYLEMLERI = listOf("onceki", "degistir", "sonraki", "ses-", "ses+")
}

/** 18.7: tuslar kimi yonetir. KARSI = kural 2 (hepsi), KARSI_TUSLAR = kural 3 (ses yerel). */
enum class MedyaHedef { YEREL, KARSI, KARSI_TUSLAR }

/** 18.7: karsi cihazdan bilinen son durum; `sonCaldiMs` null = kural 3 hakki yok. */
data class KarsiMedya(val caliyor: Boolean = false, val alindiMs: Long = 0, val sonCaldiMs: Long? = null)

/** 18.7 karar kurallari; zaman disaridan verilir (ms, tekduze saat). */
object AkilliMedya {
    const val HAK_MS = 60_000L
    const val BAYAT_MS = 15_000L

    /** "Caliyor" haberi BAYAT_MS'den eskiyse gecersizdir. */
    fun bayat(k: KarsiMedya, simdi: Long) = k.caliyor && simdi - k.alindiMs > BAYAT_MS

    /** Karsidan yeni `medya.durum`. Calarken duraklayan taraf bu ana kadar calmis sayilir. */
    fun haber(onceki: KarsiMedya?, caliyor: Boolean, simdi: Long): KarsiMedya {
        val suruyordu = onceki != null && onceki.caliyor && !bayat(onceki, simdi)
        return KarsiMedya(caliyor, simdi, if (caliyor || suruyordu) simdi else onceki?.sonCaldiMs)
    }

    /** Yerelde calma baslarsa hak duser. */
    fun yerel(k: KarsiMedya, buCaliyor: Boolean) = if (buCaliyor) k.copy(sonCaldiMs = null) else k

    private fun hakli(k: KarsiMedya, simdi: Long) = k.sonCaldiMs != null && simdi - k.sonCaldiMs <= HAK_MS

    /** Bu durum artik hicbir karari etkileyemez (unutulabilir). */
    fun bitti(k: KarsiMedya, simdi: Long) = if (k.caliyor) bayat(k, simdi) else !hakli(k, simdi)

    fun karar(ayarAcik: Boolean, bagli: Boolean, buCaliyor: Boolean, k: KarsiMedya?, simdi: Long): MedyaHedef = when {
        !ayarAcik || !bagli || buCaliyor || k == null || bitti(k, simdi) -> MedyaHedef.YEREL
        k.caliyor -> MedyaHedef.KARSI
        else -> MedyaHedef.KARSI_TUSLAR
    }

    /**
     * VolumeProvider yonu -> `medya.komut` eylemi; 0 ya da etkisiz istek null.
     * -100 / 100 / 101 = AudioManager.ADJUST_MUTE / UNMUTE / TOGGLE_MUTE.
     */
    fun sesEylemi(yon: Int, sessiz: Boolean): String? = when (yon) {
        101 -> "sessiz"
        -100 -> if (sessiz) null else "sessiz"
        100 -> if (sessiz) "sessiz" else null
        else -> if (yon > 0) "ses+" else if (yon < 0) "ses-" else null
    }
}

/** 18.4: telefonu bul suresi. */
object BulKurallari {
    const val VARSAYILAN_SN = 30
    const val EN_COK_SN = 120

    fun sure(istenen: Int?): Int = when {
        istenen == null || istenen <= 0 -> VARSAYILAN_SN
        else -> minOf(istenen, EN_COK_SN)
    }
}
