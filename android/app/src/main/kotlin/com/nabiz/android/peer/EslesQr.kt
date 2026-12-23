package com.nabiz.android.peer

import com.nabiz.android.dil.t
import java.net.URLDecoder
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

// docs/protokol.md bolum 24: QR eslesme. Alan adlari Mac tarafiyla ayni.

sealed class EslesMessage : PeerMessage()

/** tel->mac: pinsiz oturumun ilk sifreli mesaji; `kanit` = base64url(HMAC-SHA256(jeton, telefonPub || macPub)). */
data class EslesQrKanit(val kanit: String, override val id: Long? = null) : EslesMessage() {
    override fun toString() = "EslesQrKanit(id=$id)"
}

/** mac->tel: kanit dogrulandi, telefon pinlendi; iki taraf hello ile devam eder. */
data class EslesTamam(override val id: Long? = null) : EslesMessage()

/** Iki yon, alansiz (bolum 26.4): karsi taraf eslesmeyi sildi. */
data class EslesUnut(override val id: Long? = null) : EslesMessage()

internal object EslesCodec {
    fun write(m: EslesMessage, out: MutableMap<String, Any?>) {
        when (m) {
            is EslesQrKanit -> { out["t"] = "esles.qr"; out["kanit"] = m.kanit }
            is EslesTamam -> out["t"] = "esles.tamam"
            is EslesUnut -> out["t"] = "esles.unut"
        }
    }

    fun decode(t: String, o: Fields, id: Long?): PeerMessage? = when (t) {
        "esles.qr" -> EslesQrKanit(o.str("kanit"), id)
        "esles.tamam" -> EslesTamam(id)
        "esles.unut" -> EslesUnut(id)
        else -> null
    }
}

/** QR `h` listesindeki bir adres. */
data class QrAdres(val host: String, val port: Int)

/** Okunmus ve dogrulanmis Mac QR'i (bolum 24.1). */
class EslesQr(val id: String, val ad: String, val pk: ByteArray, val jeton: ByteArray, val adresler: List<QrAdres>)

enum class QrHata { NABIZ_DEGIL, SURUM, EKSIK_ALAN, GECERSIZ_ANAHTAR, GECERSIZ_JETON, ADRES_YOK }

sealed interface QrOkuma {
    class Tamam(val qr: EslesQr) : QrOkuma
    data class Hata(val neden: QrHata, val alan: String? = null) : QrOkuma
}

/** `nabiz://esles?v=1&id=..&ad=..&pk=..&t=..&h=..` ayristirici; Android Uri kullanmaz (JVM testli). */
object EslesQrCozucu {
    const val SURUM = 1
    private const val EN_COK_ADRES = 8

    fun coz(raw: String?): QrOkuma {
        val s = raw?.trim().orEmpty()
        val bas = "nabiz://esles"
        if (!s.startsWith(bas, ignoreCase = true)) return QrOkuma.Hata(QrHata.NABIZ_DEGIL)
        val kalan = s.substring(bas.length)
        if (kalan.isNotEmpty() && !kalan.startsWith("?") && !kalan.startsWith("/?")) return QrOkuma.Hata(QrHata.NABIZ_DEGIL)
        val sorgu = kalan.substringAfter('?', "").substringBefore('#')
        // Bolum 24.1: once & / = ile bol; h once tumden cozulur, sonra virgulle bolunur (host'ta virgul olmaz; %2C da tolere edilir).
        val ham = HashMap<String, String>()
        for (parca in sorgu.split('&')) {
            if (parca.isEmpty()) continue
            val k = parca.substringBefore('=')
            if (k !in ham) ham[k] = parca.substringAfter('=', "")
        }
        fun cozDeger(v: String): String? = try { URLDecoder.decode(v, "UTF-8") } catch (_: Exception) { null }
        val p = HashMap<String, String>()
        for ((k, v) in ham) if (k != "h") p[k] = cozDeger(v) ?: return QrOkuma.Hata(QrHata.NABIZ_DEGIL)
        val v = p["v"] ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "v")
        if (v.toIntOrNull() != SURUM) return QrOkuma.Hata(QrHata.SURUM, "v")
        val id = p["id"]?.trim()?.takeIf { it.isNotEmpty() } ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "id")
        val ad = p["ad"]?.trim()?.takeIf { it.isNotEmpty() } ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "ad")
        val pkS = p["pk"]?.takeIf { it.isNotEmpty() } ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "pk")
        val tS = p["t"]?.takeIf { it.isNotEmpty() } ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "t")
        val hS = ham["h"]?.takeIf { it.isNotBlank() } ?: return QrOkuma.Hata(QrHata.EKSIK_ALAN, "h")
        val pk = b64u(pkS)
        if (pk == null || !P256.isValidPoint(pk)) return QrOkuma.Hata(QrHata.GECERSIZ_ANAHTAR, "pk")
        val jeton = b64u(tS)
        if (jeton == null || jeton.size != 16) return QrOkuma.Hata(QrHata.GECERSIZ_JETON, "t")
        val adresler = (cozDeger(hS) ?: return QrOkuma.Hata(QrHata.NABIZ_DEGIL)).split(',').mapNotNull { adres(it.trim()) }.distinct().take(EN_COK_ADRES)
        if (adresler.isEmpty()) return QrOkuma.Hata(QrHata.ADRES_YOK, "h")
        return QrOkuma.Tamam(EslesQr(id, ad.take(64), pk, jeton, adresler))
    }

    /** "host:port" ya da "[ipv6]:port"; port 1..65535, host harf/rakam/.-: disinda karakter icermez. */
    fun adres(s: String): QrAdres? {
        if (s.isEmpty()) return null
        val (host, portS) = if (s.startsWith("[")) {
            val kapa = s.indexOf(']')
            if (kapa < 0 || kapa + 1 >= s.length || s[kapa + 1] != ':') return null
            s.substring(1, kapa) to s.substring(kapa + 2)
        } else {
            val i = s.lastIndexOf(':')
            if (i <= 0 || s.indexOf(':') != i) return null
            s.substring(0, i) to s.substring(i + 1)
        }
        val port = portS.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        if (host.isEmpty() || host.length > 253 || !host.all { it.isLetterOrDigit() && it.code < 128 || it == '.' || it == '-' || it == ':' || it == '%' }) return null
        return QrAdres(host, port)
    }

    private fun b64u(s: String): ByteArray? = try { Base64.getUrlDecoder().decode(s.trimEnd('=')) } catch (_: Exception) { null }
}

/** Bolum 24.2 kanit: HMAC-SHA256(anahtar = jeton, veri = telefonPub(65) || macPub(65)), base64url dolgusuz. */
object EslesKanit {
    fun ham(jeton: ByteArray, telefonPub: ByteArray, macPub: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(jeton, "HmacSHA256"))
        mac.update(telefonPub)
        mac.update(macPub)
        return mac.doFinal()
    }

    fun hesapla(jeton: ByteArray, telefonPub: ByteArray, macPub: ByteArray): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(ham(jeton, telefonPub, macPub))
}

/** PeerSession'a verilen QR baglami: beklenen Mac anahtari ve tek kullanimlik jeton. */
class QrBaglam(val pk: ByteArray, val jeton: ByteArray)

enum class QrEslesHata { AYNI_AG_DEGIL, BASKA_MAC, SURESI_DOLMUS, YANIT_YOK, SURUM, KOPTU }

/** QR eslesme ilerlemesi (arayuz). */
sealed interface QrEslesDurum {
    data object Bosta : QrEslesDurum
    data class Baglaniyor(val ad: String) : QrEslesDurum
    data class Basarili(val ad: String) : QrEslesDurum
    data class Hata(val neden: QrEslesHata) : QrEslesDurum
}

/** Oturum kapanis nedeni ve kapanistaki faz -> kullaniciya gosterilecek QR hatasi. */
fun qrEslesHatasi(kapanis: CloseReason?, sonFaz: PeerSession.Phase?): QrEslesHata = when (kapanis) {
    CloseReason.QR_MISMATCH -> QrEslesHata.BASKA_MAC
    CloseReason.QR_REJECTED -> QrEslesHata.SURESI_DOLMUS
    CloseReason.VERSION -> QrEslesHata.SURUM
    else -> if (sonFaz == PeerSession.Phase.AWAIT_QR) QrEslesHata.YANIT_YOK else QrEslesHata.KOPTU
}

object EslesMetin {
    fun qr(h: QrOkuma.Hata): String = when (h.neden) {
        QrHata.NABIZ_DEGIL -> t("Bu bir Nabız QR kodu değil. Mac'te Nabız › Telefonu bağla ekranındaki kodu okutun.")
        QrHata.SURUM -> t("Bu QR daha yeni bir Nabız sürümünden. Telefondaki Nabız'ı güncelleyin.")
        QrHata.EKSIK_ALAN, QrHata.GECERSIZ_ANAHTAR, QrHata.GECERSIZ_JETON -> t("QR kodu eksik ya da bozuk okundu. Kodu ekrana tam sığdırıp yeniden deneyin.")
        QrHata.ADRES_YOK -> t("QR'da Mac'in ağ adresi yok. Mac'in Wi‑Fi'a bağlı olduğundan emin olup kodu yenileyin.")
    }

    fun esles(h: QrEslesHata): String = when (h) {
        QrEslesHata.AYNI_AG_DEGIL -> t("Mac'e ulaşılamadı. Telefonu Mac'le aynı Wi‑Fi'a bağlayın; ilk eşleşmeden sonra uzaktan bağlantı kendiliğinden çalışır.")
        QrEslesHata.BASKA_MAC -> t("Bu QR başka bir Mac'e ait. Bağlamak istediğiniz Mac'teki kodu okutun.")
        QrEslesHata.SURESI_DOLMUS -> t("QR kodunun süresi dolmuş ya da kullanılmış. Mac'teki yeni kodu okutun.")
        QrEslesHata.YANIT_YOK -> t("Mac yanıt vermedi. Mac'teki Nabız'ı güncelleyin ya da \"QR yok mu?\" ile kodla eşleşin.")
        QrEslesHata.SURUM -> t("Mac'teki Nabız farklı sürümde. İki uygulamayı da güncelleyin.")
        QrEslesHata.KOPTU -> t("Bağlantı yarıda kesildi. Yeniden deneyin.")
    }
}
