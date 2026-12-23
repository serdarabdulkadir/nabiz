package com.nabiz.android.peer

import java.nio.ByteBuffer
import java.security.MessageDigest

// docs/protokol.md bolum 22.1: kamera veri baglantisi. Android'e bagimli degil (JVM testli).

/** `telToMac`: telefonun yazdigi yon (video); `macToTel`: tersi. */
class KameraKeys(val telToMac: ByteArray, val macToTel: ByteArray)

/** Cozulmus kamera cercevesi. */
sealed class KameraFrame {
    class Json(val text: String) : KameraFrame()
    /** `au`: H.264 Annex-B erisim birimi. */
    class Video(val ptsUs: Long, val anahtarKare: Boolean, val au: ByteArray) : KameraFrame()
}

object KameraCrypto {
    private val INFO = "nabiz/kamera/v1".toByteArray(Charsets.US_ASCII)

    /**
     * HKDF-SHA256(ikm = oturum okm[0..64), salt = SHA-256(UTF-8 oturum), info = "nabiz/kamera/v1", L = 64).
     * `[0..32)` tel->mac, `[32..64)` mac->tel (Aktar kalibi: gonderen = video ureten telefon).
     */
    fun deriveKeys(sessionOkm: ByteArray, oturum: String): KameraKeys {
        require(sessionOkm.size == 64) { "oturum anahtar malzemesi 64 bayt olmali" }
        val salt = MessageDigest.getInstance("SHA-256").digest(oturum.toByteArray(Charsets.UTF_8))
        val okm = hkdfSha256(sessionOkm, salt, INFO, 64)
        return KameraKeys(okm.copyOfRange(0, 32), okm.copyOfRange(32, 64))
    }
}

object KameraFraming {
    const val KIND_JSON: Byte = 0x01
    const val KIND_VIDEO: Byte = 0x03
    /** tur(1) + pts(8) + bayrak(1). */
    const val VIDEO_HEADER = 10
    /** Erisim birimi en cok 1 048 000 bayt (bolum 22.1); daha buyukse telefon kareyi atlar. */
    const val MAX_AU = 1_048_000

    fun jsonPlain(text: String): ByteArray = byteArrayOf(KIND_JSON) + text.toByteArray(Charsets.UTF_8)

    /** `0x03 || pts_us(u64 BE) || bayrak(1: anahtar kare) || erisim birimi`. */
    fun videoPlain(ptsUs: Long, anahtarKare: Boolean, au: ByteArray, off: Int = 0, len: Int = au.size): ByteArray {
        require(ptsUs >= 0) { "pts gecersiz" }
        require(len in 0..MAX_AU) { "erisim birimi cok buyuk" }
        return ByteBuffer.allocate(VIDEO_HEADER + len)
            .put(KIND_VIDEO).putLong(ptsUs).put(if (anahtarKare) 1 else 0).put(au, off, len).array()
    }

    fun parse(plain: ByteArray): KameraFrame {
        if (plain.isEmpty()) throw PeerProtocolException("bos cerceve")
        return when (plain[0]) {
            KIND_JSON -> KameraFrame.Json(String(plain, 1, plain.size - 1, Charsets.UTF_8))
            KIND_VIDEO -> {
                if (plain.size < VIDEO_HEADER) throw PeerProtocolException("video cercevesi kisa")
                val bb = ByteBuffer.wrap(plain, 1, 9)
                val pts = bb.long
                val flag = bb.get().toInt() and 0xFF
                if (pts < 0) throw PeerProtocolException("pts gecersiz")
                KameraFrame.Video(pts, flag and 1 == 1, plain.copyOfRange(VIDEO_HEADER, plain.size))
            }
            else -> throw PeerProtocolException("bilinmeyen cerceve turu")
        }
    }

    /** Ilk duz cerceve: `{"t":"kamera.baglan","oturum":"<uuid>"}`. */
    fun baglan(oturum: String): ByteArray = PeerJson.write(mapOf("t" to "kamera.baglan", "oturum" to oturum)).toByteArray(Charsets.UTF_8)

    /** `{"t":"cozunurluk","w":..,"h":..}`. */
    fun cozunurluk(w: Int, h: Int): String = PeerJson.write(mapOf("t" to "cozunurluk", "w" to w, "h" to h))
    /** `0x01` kontrol: Mac goruntuyu `derece` saat yonunde dondurur, `ayna` ise yatay aynalar (on kamera). */
    fun yon(derece: Int, ayna: Boolean): String = PeerJson.write(mapOf("t" to "yon", "derece" to derece, "ayna" to ayna))
}

/** Kamera goruntu yonu (saf, testli). */
object KameraYon {
    /** OrientationEventListener acisi (0-359, -1 bilinmiyor) -> en yakin 0/90/180/270; bilinmiyorsa onceki. */
    fun yuvarla(aci: Int, onceki: Int): Int = if (aci < 0) onceki else ((aci + 45) / 90 % 4) * 90

    /**
     * Sensor yonu + cihaz donusu: arka kamerada (sensor - cihaz), on kamerada (sensor + cihaz) mod 360
     * (Camera2 JPEG_ORIENTATION hesabi). On kamera aynali gosterilir.
     */
    fun hesap(sensorDerece: Int, cihazDerece: Int, on: Boolean): Pair<Int, Boolean> {
        val s = Math.floorMod(sensorDerece, 360)
        val d = Math.floorMod(cihazDerece, 360)
        val derece = if (on) (s + d) % 360 else Math.floorMod(s - d, 360)
        return derece to on
    }
}

/** Kamera akis profili: uzak odada en cok 720p/30 ve 4 Mbps; yerelde 1080p 8 Mbps, 720p 4 Mbps. */
data class KameraProfil(val boy: Int, val fps: Int, val bitrate: Int) {
    val genislik: Int get() = boy * 16 / 9
    companion object {
        fun sec(boy: Int, fps: Int, uzak: Boolean): KameraProfil {
            var b = if (boy >= 1080) 1080 else 720
            var f = if (fps >= 60) 60 else 30
            if (uzak) { b = 720; f = 30 }
            val bps = when {
                uzak -> 4_000_000
                b == 1080 -> 8_000_000
                else -> 4_000_000
            }
            return KameraProfil(b, f, bps)
        }
    }
}
