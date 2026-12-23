package com.nabiz.android.aktar

/** Disaridan gelen paylasim adresi kurali (saf Kotlin, JVM testli). */
object PaylasimKurali {
    /**
     * Yalniz `content://`, ve Nabiz'in kendi saglayicilari HARIC. `file://` ya da kendi saglayicimiz kabul edilseydi baska bir
     * uygulama, Nabiz'in yetkisiyle kendi okuyamadigi ozel dosyalari gonderttirebilirdi.
     */
    fun kabul(sema: String?, yetki: String?, paket: String): Boolean {
        if (!sema.equals("content", ignoreCase = true)) return false
        // "0@com.nabiz.android.pano": kullanici oneki atilir.
        val ad = yetki?.substringAfterLast('@')?.lowercase()?.takeIf { it.isNotEmpty() } ?: return false
        val p = paket.lowercase()
        return ad != p && !ad.startsWith("$p.")
    }
}
