package com.nabiz.android.peer

import java.security.MessageDigest
import java.util.Base64

// docs/protokol.md bolum 17: uzak oda (eslesmis cihazlar bulut oda roleyi uzerinden). Saf mantik, Android'e bagimli degil.

/** `odaId` (24 karakter base64url) ve misafir adresinin parcasi; `hostToken` yalniz Mac'te (host) kullanilir. */
class UzakOdaKimlik(val odaId: String, val hostToken: String)

object UzakOda {
    const val VARSAYILAN_SITE = "https://nabiz.nabiz-bulut-oda.workers.dev"
    private val SALT_ETIKET = "nabiz/uzak-oda/v1".toByteArray(Charsets.US_ASCII)
    private val b64u = Base64.getUrlEncoder().withoutPadding()

    /**
     * `ortak` = ECDH(kendi ozel, karsinin sabitlenmis acik anahtari) 32 bayt; `macPub` / `telefonPub` 65 bayt X9.63.
     * okm = HKDF-SHA256(ikm = ortak, salt = SHA-256("nabiz/uzak-oda/v1"), info = macPub || telefonPub, L = 64);
     * odaId = b64url(okm[0..18)), hostToken = b64url(okm[18..50)) (dolgusuz).
     */
    fun kimlik(ortak: ByteArray, macPub: ByteArray, telefonPub: ByteArray): UzakOdaKimlik {
        val salt = MessageDigest.getInstance("SHA-256").digest(SALT_ETIKET)
        val okm = hkdfSha256(ortak, salt, macPub + telefonPub, 64)
        return UzakOdaKimlik(b64u.encodeToString(okm.copyOfRange(0, 18)), b64u.encodeToString(okm.copyOfRange(18, 50)))
    }

    private fun kok(site: String): String = site.trim().trimEnd('/')

    private fun ws(site: String): String? {
        val s = kok(site)
        return when {
            s.startsWith("https://") -> "wss://" + s.removePrefix("https://")
            s.startsWith("http://") -> "ws://" + s.removePrefix("http://")
            else -> null
        }
    }

    /** `wss://<site>/ws/<odaId>?r=g` */
    fun misafirWs(site: String, odaId: String): String? = ws(site)?.let { "$it/ws/$odaId?r=g" }

    /** Role "kapat" mesaji (hedef no soyulduktan sonra): ikili `0xFF 0x00`. */
    fun kapatmaMesaji(m: ByteArray): Boolean = m.size == 2 && m[0] == 0xFF.toByte() && m[1] == 0.toByte()

    val KAPAT: ByteArray get() = byteArrayOf(0xFF.toByte(), 0)
}

/** Ag durumu (Android'de ConnectivityManager, testte sahte). */
interface NetworkProbe {
    fun hasNetwork(): Boolean
    fun hasWifi(): Boolean
}

/** NabizClient'a verilen uzak oda destegi; `enabled` Ayarlar > Uzaktan erisim. */
class RelaySupport(
    val enabled: () -> Boolean,
    val site: () -> String,
    val network: NetworkProbe,
    val now: () -> Long = { System.currentTimeMillis() },
)

enum class UzakYol { YEREL, UZAK, BEKLE }

/**
 * Yerel / uzak secimi (bolum 17.3): yerel kesif (NSD + UDP + son adres) 8 sn icinde oturum kuramazsa ve ag varsa uzak;
 * Wi-Fi yoksa (mobil veri) hemen uzak. Uzak oturum surerken yerel kesif pinli Mac'i bulursa uzak kapatilir.
 */
class UzakSecim(private val simdi: () -> Long, private val yerelBeklemeMs: Long = YEREL_BEKLEME_MS) {
    private var basladi = -1L

    fun aramaBasladi() { basladi = simdi() }

    fun karar(yerelVar: Boolean, wifiVar: Boolean, agVar: Boolean, uzakAcik: Boolean, pinli: Boolean): UzakYol {
        if (yerelVar) return UzakYol.YEREL
        if (!uzakAcik || !pinli || !agVar) return UzakYol.BEKLE
        if (!wifiVar) return UzakYol.UZAK
        return if (basladi >= 0 && simdi() - basladi >= yerelBeklemeMs) UzakYol.UZAK else UzakYol.BEKLE
    }

    /** Uzak oturum bagliyken yerel pinli Mac bulunduysa yerele gec (uzak kapatilir). */
    fun yerelGec(uzakBagli: Boolean, yerelVar: Boolean): Boolean = uzakBagli && yerelVar

    companion object {
        const val YEREL_BEKLEME_MS = 8_000L

        /** Uzak mumkunken yerel arama bekleme suresi geri cekilmeden kisa olamaz (8 sn + pay). */
        fun beklemeMs(geriCekilmeMs: Long, uzakMumkun: Boolean): Long =
            if (uzakMumkun) maxOf(geriCekilmeMs, YEREL_BEKLEME_MS + 1_000) else geriCekilmeMs
    }
}
