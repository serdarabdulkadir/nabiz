package com.nabiz.android.bulut

import com.nabiz.android.dil.t
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerAead
import com.nabiz.android.peer.PeerCryptoException
import com.nabiz.android.peer.hkdfSha256
import com.nabiz.android.peer.hmacSha256
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.SecureRandom
import java.util.Base64

// Bulut oda (Cloudflare roleyi) kripto, cerceve ve adres yardimcilari. docs/protokol.md bolum 16.
// Mac'teki BulutOda.swift'in Kotlin karsiligi; sayfa tarafi (web/public/index.html) ve web/test/vektor.json ile ayni cikti.

class BulutOdaHata(message: String) : Exception(message)

object BulutOdaSabit {
    /** Dosya parcasi (acik metin) en cok 512 KiB. */
    const val PARCA = 524_288
    /** Gonderen, alicinin son onayindan en cok 16 MiB onde gider; alici her 8 MiB'da `tamam` yollar. */
    const val PENCERE = 16L shl 20
    const val ONAY_ARALIGI = 8L shl 20
    const val MAKS_MESAJ = 1_048_576
    const val HEPSI = 0xFFFF_FFFFL
    const val MAKS_MISAFIR = 8
    val INFO = "nabiz/oda/v1".toByteArray(Charsets.US_ASCII)
}

/** HKDF-SHA256(ikm = ECDH, salt = k, info = "nabiz/oda/v1", 64): gh = [0,32) misafir->host, hg = [32,64) host->misafir. */
class BulutOdaAnahtar(val okm: ByteArray) {
    val gh: ByteArray = okm.copyOfRange(0, 32)
    val hg: ByteArray = okm.copyOfRange(32, 64)
}

object BulutOdaKripto {
    /** HMAC-SHA256(k, "g" || misafirPub) */
    fun misafirMac(k: ByteArray, pub: ByteArray): ByteArray = hmacSha256(k, byteArrayOf(0x67), pub)

    /** HMAC-SHA256(k, "h" || misafirPub || hostPub) */
    fun hostMac(k: ByteArray, misafirPub: ByteArray, hostPub: ByteArray): ByteArray = hmacSha256(k, byteArrayOf(0x68), misafirPub, hostPub)

    fun misafirMacDogru(k: ByteArray, pub: ByteArray, mac: ByteArray): Boolean = MessageDigest.isEqual(misafirMac(k, pub), mac)

    /** `karsi`: karsi tarafin acik anahtari (65 bayt X9.63). Gecersiz nokta: PeerCryptoException. */
    fun anahtar(ozel: PrivateKey, karsi: ByteArray, k: ByteArray): BulutOdaAnahtar {
        val s = P256.ecdh(ozel, P256.publicFromX963(karsi))
        return BulutOdaAnahtar(hkdfSha256(s, k, BulutOdaSabit.INFO, 64))
    }

    /** sayac(8 BE) || AES-256-GCM(nonce = 4 sifir || sayac, AAD = sayac) || etiket */
    fun muhurle(acik: ByteArray, key: ByteArray, sayac: Long): ByteArray = PeerAead.seal(key, sayac, acik)

    /** Sayac `sonSayac`tan buyuk (imzasiz) olmali: tekrar / geri sayac reddedilir. */
    fun ac(veri: ByteArray, key: ByteArray, sonSayac: Long): Pair<Long, ByteArray> {
        if (veri.size < 24) throw BulutOdaHata("paket kisa")
        val sayac = ByteBuffer.wrap(veri, 0, 8).long
        if (java.lang.Long.compareUnsigned(sayac, sonSayac) <= 0) throw BulutOdaHata("tekrar")
        try { return PeerAead.open(key, veri) } catch (e: PeerCryptoException) { throw BulutOdaHata("cozulemedi") }
    }

    fun be32(v: Long): ByteArray = byteArrayOf((v ushr 24).toByte(), (v ushr 16).toByte(), (v ushr 8).toByte(), v.toByte())
    fun be64(v: Long): ByteArray = ByteBuffer.allocate(8).putLong(v).array()
    fun rd32(d: ByteArray, p: Int): Long = (0 until 4).fold(0L) { a, i -> (a shl 8) or (d[p + i].toLong() and 0xFF) }
    fun rd64(d: ByteArray, p: Int): Long = ByteBuffer.wrap(d, p, 8).long
}

/** Sifreli icerik: ilk bayt tur. 0x01 JSON kontrol, 0x02 parca = fid(u32 BE) || ofset(u64 BE) || bayt (<= 512 KiB). */
sealed class BulutOdaIcerik {
    class Json(val veri: ByteArray) : BulutOdaIcerik()
    class Parca(val fid: Long, val ofset: Long, val bayt: ByteArray) : BulutOdaIcerik()

    fun kodla(): ByteArray = when (this) {
        is Json -> byteArrayOf(1) + veri
        is Parca -> byteArrayOf(2) + BulutOdaKripto.be32(fid) + BulutOdaKripto.be64(ofset) + bayt
    }

    companion object {
        fun coz(d: ByteArray): BulutOdaIcerik? {
            if (d.isEmpty()) return null
            if (d[0].toInt() == 1) return Json(d.copyOfRange(1, d.size))
            if (d[0].toInt() == 2 && d.size >= 13) {
                if (d.size - 13 > BulutOdaSabit.PARCA) return null
                return Parca(BulutOdaKripto.rd32(d, 1), BulutOdaKripto.rd64(d, 5), d.copyOfRange(13, d.size))
            }
            return null
        }
    }
}

/** Role cercevesi: host -> misafir `hedef(u32 BE) || yuk`; misafir -> host `misafirNo(u32 BE) || yuk`. */
object BulutOdaRole {
    fun hostCercevesi(hedef: Long, yuk: ByteArray): ByteArray = BulutOdaKripto.be32(hedef) + yuk

    fun misafirCercevesiCoz(veri: ByteArray): Pair<Long, ByteArray>? {
        if (veri.size < 4) return null
        return BulutOdaKripto.rd32(veri, 0) to veri.copyOfRange(4, veri.size)
    }
}

object BulutOdaLink {
    const val VARSAYILAN_SITE = "https://nabiz.nabiz-bulut-oda.workers.dev"
    private val b64u = Base64.getUrlEncoder().withoutPadding()
    private val rnd = SecureRandom()

    fun b64u(b: ByteArray): String = b64u.encodeToString(b)
    fun b64uCoz(s: String): ByteArray? = try { Base64.getUrlDecoder().decode(s) } catch (_: Exception) { null }

    fun rastgele(n: Int): ByteArray = ByteArray(n).also { rnd.nextBytes(it) }

    /** 16 rastgele bayt -> 22 karakter base64url. */
    fun yeniOdaId(): String = b64u(rastgele(16))

    /** 32 rastgele bayt -> 43 karakter base64url. */
    fun yeniToken(): String = b64u(rastgele(32))

    private fun kok(site: String): String = site.trim().trimEnd('/')

    /** Sayfa adresi: https://<site>/#o=<oda>&k=<base64url k>. Anahtar URL parcasinda, siteye gitmez. */
    fun sayfa(site: String, oda: String, k: ByteArray): String = "${kok(site)}/#o=$oda&k=${b64u(k)}"

    /**
     * Host WebSocket adresi: wss://<site>/ws/<oda>?r=h (http -> ws, yerel deneme icin). Host belirteci URL'de DEGIL,
     * `Sec-WebSocket-Protocol: nabiz.<token>` basliginda gider (`hostProtokol`): adres loglarinda gorunmez.
     */
    fun hostWs(site: String, oda: String): String? {
        val s = kok(site)
        val ws = when {
            s.startsWith("https://") -> "wss://" + s.removePrefix("https://")
            s.startsWith("http://") -> "ws://" + s.removePrefix("http://")
            else -> return null
        }
        return "$ws/ws/$oda?r=h"
    }

    /** Host belirteci alt protokol degeri (Worker `nabiz.<token>` kabul eder; eski `?t=` sorgusu da calisir). */
    fun hostProtokol(token: String): String = "nabiz.$token"
}

object BulutOdaUA {
    /** Kullanici ajanindan kisa ad ve glif tahmini. */
    fun tahmin(ua: String?): Pair<String, String> {
        val u = ua.orEmpty()
        val os = when {
            u.contains("iPhone") -> "iPhone" to "iphone"
            u.contains("iPad") -> "iPad" to "ipad"
            u.contains("Android") -> "Android" to "smartphone"
            u.contains("Windows") -> "Windows" to "pc"
            u.contains("Linux") || u.contains("X11") -> "Linux" to "desktopcomputer"
            u.contains("Macintosh") -> "Mac" to "laptopcomputer"
            else -> t("Tarayıcı") to "globe"
        }
        val browser = when {
            u.contains("Edg/") || u.contains("EdgA/") || u.contains("EdgiOS/") -> "Edge"
            u.contains("Firefox/") || u.contains("FxiOS/") -> "Firefox"
            u.contains("CriOS/") || u.contains("Chrome/") -> "Chrome"
            u.contains("Safari/") -> "Safari"
            else -> ""
        }
        val ad = if (browser.isEmpty() || os.first == t("Tarayıcı")) os.first else "${os.first} · $browser"
        return ad to os.second
    }
}
