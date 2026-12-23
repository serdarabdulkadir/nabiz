package com.nabiz.android.phone

import android.media.AudioManager

/** Telefon kontrolu kurallari (docs/protokol.md bolum 21); Android'e bagli olmayan, JVM'de test edilen kisim. */
object TelKontrolRules {
    val ZIL_EYLEMLERI = setOf("sessiz", "titresim", "sesli")
    val EYLEMLER = setOf("kilitle", "uyandir") + ZIL_EYLEMLERI

    /** AudioManager.ringerMode -> tel.state `zilModu`. */
    fun zilModuAdi(ringerMode: Int): String = when (ringerMode) {
        AudioManager.RINGER_MODE_SILENT -> "sessiz"
        AudioManager.RINGER_MODE_VIBRATE -> "titresim"
        else -> "sesli"
    }

    /** Zil modu eylemi -> AudioManager.ringerMode; zil modu eylemi degilse null. */
    fun ringerModu(eylem: String): Int? = when (eylem) {
        "sessiz" -> AudioManager.RINGER_MODE_SILENT
        "titresim" -> AudioManager.RINGER_MODE_VIBRATE
        "sesli" -> AudioManager.RINGER_MODE_NORMAL
        else -> null
    }

    /** Kilitle: anahtar kapali ya da cihaz yoneticisi etkin degilse `izin_yok`; aksi halde null (uygulanabilir). */
    fun kilitIzniSonucu(anahtarAcik: Boolean, yoneticiEtkin: Boolean): String? =
        if (anahtarAcik && yoneticiEtkin) null else "izin_yok"

    /** Sessiz mod Android 7+ icin Rahatsiz Etme erisimi ister; yoksa `izin_yok`. Titresim ve sesli izin istemez. */
    fun zilIzniSonucu(eylem: String, politikaErisimi: Boolean): String? =
        if (eylem == "sessiz" && !politikaErisimi) "izin_yok" else null
}
