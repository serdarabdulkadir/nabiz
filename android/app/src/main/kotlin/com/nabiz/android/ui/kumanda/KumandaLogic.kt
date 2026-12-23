package com.nabiz.android.ui.kumanda

import com.nabiz.android.dil.tk
import com.nabiz.android.dil.t
import com.nabiz.android.peer.Dalga3Message
import com.nabiz.android.peer.KumandaFare
import com.nabiz.android.peer.KumandaKaydir
import com.nabiz.android.peer.KumandaKlavye
import com.nabiz.android.peer.KumandaTik
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.sign

// docs/protokol.md bolum 22.3: telefon = Mac kumandasi. Compose'dan ayri, JVM testli.

/** Touchpad'den cikan soyut jest. */
sealed class Jest {
    /** Tek parmak tasima (dp/piksel). */
    data class Tasi(val dx: Float, val dy: Float) : Jest()
    /** Kisa dokunus; `parmak` 1 = sol tik, 2 = sag tik, 3 = orta tik. */
    data class Dokun(val parmak: Int) : Jest()
    /** Hizli iki dokunus (tek parmak) = cift tik. */
    object CiftDokun : Jest()
    /** Iki parmak kaydirma. */
    data class Kaydir(val dx: Float, val dy: Float) : Jest()
    /** Uzun bas: surukleme baslar (sol tus basili). */
    object SurukleBasla : Jest()
    object SurukleBitir : Jest()
}

object KumandaEsleme {
    /** Jesti mesaja cevirir. Tasima / kaydirma birlestiriciden gecmeli; burada tek mesaja donusur. */
    fun mesaj(j: Jest): Dalga3Message = when (j) {
        is Jest.Tasi -> KumandaFare(Hizlanma.uygula(j.dx).toDouble(), Hizlanma.uygula(j.dy).toDouble())
        is Jest.Dokun -> KumandaTik(when (j.parmak) { 2 -> "sag"; 3 -> "orta"; else -> "sol" })
        Jest.CiftDokun -> KumandaTik("sol", cift = true)
        is Jest.Kaydir -> KumandaKaydir(j.dx.toDouble(), j.dy.toDouble())
        Jest.SurukleBasla -> KumandaTik("sol", basili = true)
        Jest.SurukleBitir -> KumandaTik("sol", basili = false)
    }

    /** Klavye: sistem klavyesinden gelen metin farki. Silme `sil` tusu, yeni satir `enter`. */
    fun metinFarki(eski: String, yeni: String): List<KumandaKlavye> {
        if (eski == yeni) return emptyList()
        var ortak = 0
        val n = min(eski.length, yeni.length)
        while (ortak < n && eski[ortak] == yeni[ortak]) ortak++
        val out = ArrayList<KumandaKlavye>()
        repeat(eski.length - ortak) { out += KumandaKlavye(tus = "sil") }
        val eklenen = yeni.substring(ortak)
        val sb = StringBuilder()
        for (ch in eklenen) {
            if (ch == '\n') {
                if (sb.isNotEmpty()) { out += KumandaKlavye(metin = sb.toString()); sb.clear() }
                out += KumandaKlavye(tus = "enter")
            } else sb.append(ch)
        }
        if (sb.isNotEmpty()) out += KumandaKlavye(metin = sb.toString())
        return out
    }
}

/** Fare hizlanmasi telefonda (spesifikasyon): yavas hareket hassas, hizli hareket buyutulur. */
object Hizlanma {
    const val TABAN = 1.0f
    fun uygula(d: Float): Float {
        val a = abs(d)
        val k = TABAN + min(a / 12f, 1.5f)   // 1x .. 2.5x
        return d.sign * a * k
    }
}

/**
 * Fare / kaydirma deltalarini biriktirir; en cok `hz` mesaj/sn yollar (varsayilan 60).
 * `ekle` her dokunus olayinda, `bosalt(simdiMs)` her karede cagrilir; zamani gelmediyse null.
 */
class DeltaBirlestirici(private val hz: Int = 60) {
    private val aralikMs: Long = (1000L + hz - 1) / hz
    private var fx = 0f; private var fy = 0f
    private var kx = 0f; private var ky = 0f
    private var son = Long.MIN_VALUE / 2

    fun tasi(dx: Float, dy: Float) { fx += dx; fy += dy }
    fun kaydir(dx: Float, dy: Float) { kx += dx; ky += dy }
    val bos: Boolean get() = fx == 0f && fy == 0f && kx == 0f && ky == 0f

    /** Zamani geldiyse birikeni mesaja cevirip sifirlar (once tasima, sonra kaydirma). */
    fun bosalt(simdiMs: Long): List<Dalga3Message> {
        if (bos || simdiMs - son < aralikMs) return emptyList()
        son = simdiMs
        val out = ArrayList<Dalga3Message>(2)
        if (fx != 0f || fy != 0f) { out += KumandaEsleme.mesaj(Jest.Tasi(fx, fy)); fx = 0f; fy = 0f }
        if (kx != 0f || ky != 0f) { out += KumandaKaydir(kx.toDouble(), ky.toDouble()); kx = 0f; ky = 0f }
        return out
    }
}

/** Dokunus siniflandirma esikleri (dokun mu, tasima mi). */
object DokunusKurali {
    const val DOKUN_MAKS_MS = 300L
    const val DOKUN_MAKS_YOL = 10f
    const val CIFT_ARALIK_MS = 280L
    const val UZUN_BAS_MS = 450L

    /** Parmaklar kalktiginda: sure kisa ve yol az ise dokunus. */
    fun dokunusMu(sureMs: Long, yol: Float): Boolean = sureMs <= DOKUN_MAKS_MS && yol <= DOKUN_MAKS_YOL

    fun yol(dx: Float, dy: Float): Float = hypot(dx, dy)
}

/** Kumandanin kullanilamadigi durum (olay yollanmaz). Oncelik: bagli degil > Mac kilitli > Mac'te kapali. */
enum class KumandaEngel(val trBaslik: String, val trMetin: String) {
    BAGLI_DEGIL(tk("Mac'e bağlı değil"), tk("Mac'te Nabız açık ve aynı ağda ya da uzak odada olmalı. Bağlanınca kumanda hazır olur.")),
    MAC_KILITLI(tk("Mac kilitli"), tk("Mac'in kilidini açın; kilitliyken kumanda olayı yollanmaz.")),
    KAPALI_YEREL(tk("Mac'te kumanda kapalı"), tk("Mac Ayarlar > Kumanda'dan açın. Mac'te Erişilebilirlik izni de gerekir.")),
    KAPALI_UZAK(tk("Uzaktan kumanda kapalı"), tk("Mac Ayarlar > Kumanda'da uzaktan kumandayı açın ya da Mac ile aynı ağa geçin."));

    val baslik: String get() = t(trBaslik)
    val metin: String get() = t(trMetin)
}

object KumandaKurali {
    /** `izin == null`: Mac henuz `kumanda.durum` yollamadi (eski surum); engel sayilmaz. */
    fun engel(bagli: Boolean, izin: Boolean?, via: com.nabiz.android.peer.LinkVia, macKilitli: Boolean): KumandaEngel? = when {
        !bagli -> KumandaEngel.BAGLI_DEGIL
        macKilitli -> KumandaEngel.MAC_KILITLI
        izin == false -> if (via == com.nabiz.android.peer.LinkVia.LOCAL) KumandaEngel.KAPALI_YEREL else KumandaEngel.KAPALI_UZAK
        else -> null
    }
}
