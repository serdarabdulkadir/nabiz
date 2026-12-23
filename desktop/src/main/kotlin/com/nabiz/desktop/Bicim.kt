package com.nabiz.desktop

/** Gosterim bicimleri (Turkce: ondalik virgul). Saf, JVM testli. */
object Bicim {
    fun bayt(n: Long): String {
        if (n < 1024) return "$n B"
        val birim = listOf("KB", "MB", "GB", "TB")
        var v = n / 1024.0
        var i = 0
        while (v >= 1024 && i < birim.size - 1) { v /= 1024; i++ }
        val s = if (v >= 100) "%.0f".format(java.util.Locale.ROOT, v) else "%.1f".format(java.util.Locale.ROOT, v)
        return s.replace('.', ',') + " " + birim[i]
    }

    /** Saniyeyi "3 g 4 sa", "4 sa 5 dk", "5 dk" bicimine cevirir. */
    fun sure(sn: Long): String {
        val dk = sn / 60
        val sa = dk / 60
        val g = sa / 24
        return when {
            g > 0 -> "$g g ${sa % 24} sa"
            sa > 0 -> "$sa sa ${dk % 60} dk"
            else -> "$dk dk"
        }
    }
}
