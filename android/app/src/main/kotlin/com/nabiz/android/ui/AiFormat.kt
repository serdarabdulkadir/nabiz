package com.nabiz.android.ui

import com.nabiz.android.dil.tk
import com.nabiz.android.dil.t
import com.nabiz.android.peer.AiLimit
import com.nabiz.android.peer.AiProvider
import java.time.Instant
import java.time.ZoneId

/** AI sekmesi icin saf bicimlendirme (docs/protokol.md bolum 12). */
object AiFormat {
    /**
     * On yuze giren iki limit: 1. ilk genel limit (kisa pencere); 2. ikinci genel limit, ama genel olmayan bir limit
     * %90+ ve ikinci genelden doluysa en dolu o. Genel limit yetmezse en dolu digerleriyle tamamlanir.
     */
    fun frontLimits(limits: List<AiLimit>): List<AiLimit> {
        val general = limits.filter { it.genel }
        val first = general.firstOrNull() ?: limits.maxByOrNull { it.yuzde } ?: return emptyList()
        val secondGeneral = general.getOrNull(1)
        val hot = limits.filter { !it.genel && it !== first && it.yuzde >= 90 }.maxByOrNull { it.yuzde }
        val second = when {
            hot != null && (secondGeneral == null || hot.yuzde > secondGeneral.yuzde) -> hot
            secondGeneral != null -> secondGeneral
            else -> limits.filter { it !== first }.maxByOrNull { it.yuzde }
        }
        return listOfNotNull(first, second)
    }

    /** "2 sa 10 dk", "3 g 4 sa", "45 dk"; 1 dakikadan azsa "1 dk'dan az". */
    fun remaining(seconds: Long): String {
        if (seconds < 60) return t("1 dk'dan az")
        val d = seconds / 86_400
        val h = seconds % 86_400 / 3_600
        val m = seconds % 3_600 / 60
        return when {
            d > 0 -> if (h > 0) t("%1\$s g %2\$s sa", d, h) else t("%1\$s g", d)
            h > 0 -> if (m > 0) t("%1\$s sa %2\$s dk", h, m) else t("%1\$s sa", h)
            else -> t("%1\$s dk", m)
        }
    }

    /** Sayinin okunusuna gore -da/-de/-ta/-te (0..59 dakika ya da 0..23 saat). */
    fun suffix(n: Int): String {
        if (n % 10 == 0) return when (n) { 0, 10, 30 -> "da"; 40 -> "ta"; else -> "de" }
        return when (n % 10) { 3, 4, 5 -> "te"; 6, 9 -> "da"; else -> "de" }
    }

    /** "14:36'da açılır"; baska gunse "Cum 14:36'da açılır"; gecmisse null. */
    fun resetText(epochSec: Long?, nowSec: Long, zone: ZoneId = ZoneId.systemDefault()): String? {
        if (epochSec == null || epochSec < nowSec) return null
        val dt = Instant.ofEpochSecond(epochSec).atZone(zone)
        val hm = "%02d:%02d".format(dt.hour, dt.minute)
        // Okunus son sayiya gore: dakika 0 degilse dakika, degilse saat.
        val suf = suffix(if (dt.minute != 0) dt.minute else dt.hour)
        val sameDay = dt.toLocalDate() == Instant.ofEpochSecond(nowSec).atZone(zone).toLocalDate()
        val day = if (sameDay) "" else t(DAYS[dt.dayOfWeek.value - 1]) + " "
        return t("%1\$s%2\$s'%3\$s açılır", day, hm, suf)
    }

    private val DAYS = listOf(tk("Pzt"), tk("Sal"), tk("Çar"), tk("Per"), tk("Cum"), tk("Cmt"), tk("Paz"))

    /** Uzun biçim: "33 dakika", "2 saat 10 dakika", "3 gün 4 saat" ve -da/-te/-de eki. */
    fun remainingLong(seconds: Long): String {
        if (seconds < 60) return t("1 dakikadan az")
        val d = seconds / 86_400
        val h = seconds % 86_400 / 3_600
        val m = seconds % 3_600 / 60
        return when {
            d > 0 -> if (h > 0) t("%1\$s gün %2\$s saat", d, h) else t("%1\$s gün", d)
            h > 0 -> if (m > 0) t("%1\$s saat %2\$s dakika", h, m) else t("%1\$s saat", h)
            else -> t("%1\$s dakika", m)
        }
    }

    private fun tukenmeText(sec: Long): String {
        if (sec < 60) return t("Bu hızla 1 dakikadan az sürede tükenir")
        val text = remainingLong(sec)
        // Turkce ek son birime gore: dakika -da, saat -te, gun -de.
        val d = sec / 86_400
        val h = sec % 86_400 / 3_600
        val m = sec % 3_600 / 60
        val suf = when { d > 0 && h == 0L -> "de"; d > 0 -> "te"; h > 0 && m > 0 -> "da"; h > 0 -> "te"; else -> "da" }
        return t("Bu hızla %1\$s%2\$s tükenir", text, suf)
    }

    /** Sifirlanmaya kalan sure ("3 sa 50 dk", "6 g 17 sa"); gecmis ya da yoksa null. */
    fun untilReset(epochSec: Long?, nowSec: Long): String? =
        if (epochSec == null || epochSec <= nowSec) null else remaining(epochSec - nowSec)

    /** Tempo rozeti: on yuzde %100 ise "Doldu", tukenme varsa en yakini; yoksa null. */
    fun tempo(p: AiProvider): String? {
        val front = frontLimits(p.limitler)
        if (front.any { it.yuzde >= 100 }) return t("Doldu")
        return front.mapNotNull { it.tukenme }.filter { it > 0 }.minOrNull()?.let { tukenmeText(it) }
    }

    /** "Şimdi güncellendi", "2 dk önce güncellendi", "3 sa önce güncellendi"; zaman yoksa null. */
    fun updatedText(epochSec: Long?, nowSec: Long): String? {
        if (epochSec == null) return null
        val d = (nowSec - epochSec).coerceAtLeast(0)
        return when {
            d < 60 -> t("Şimdi güncellendi")
            d < 3_600 -> t("%1\$s dk önce güncellendi", d / 60)
            d < 86_400 -> t("%1\$s sa önce güncellendi", d / 3_600)
            else -> t("%1\$s g önce güncellendi", d / 86_400)
        }
    }

    /** Kart basligi: "Claude" ya da hesap varsa "Claude · İş". */
    fun title(p: AiProvider): String = if (p.hesap.isNullOrBlank()) p.ad else p.ad + " · " + p.hesap

    /** Rozet yoksa saglayici notu. */
    fun note(p: AiProvider): String? = tempo(p) ?: p.notu
}
