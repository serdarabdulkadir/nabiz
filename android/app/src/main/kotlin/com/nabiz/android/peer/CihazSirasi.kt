package com.nabiz.android.peer

/** docs/protokol.md bolum 26.2: iki bilgisayar arasinda kimin dinleyecegi. Saf kural, android.* yok. */
object CihazSirasi {
    /**
     * `benim` ile `karsi` cihazId'leri kucuk harfe cevrilip ASCII sirayla karsilastirilir; kucuk olan dinler.
     * Esitse (kendi kendine baglanti) `false`: cagiran baglantiyi kapatir.
     */
    fun benDinlerim(benim: String, karsi: String): Boolean {
        // Yalniz A-Z kucultulur, UTF-8 baytlari isaretsiz karsilastirilir: Swift ile ASCII disinda da ayni sonuc.
        val a = kucuk(benim).toByteArray(Charsets.UTF_8)
        val b = kucuk(karsi).toByteArray(Charsets.UTF_8)
        for (i in 0 until minOf(a.size, b.size)) {
            val x = a[i].toInt() and 0xFF
            val y = b[i].toInt() and 0xFF
            if (x != y) return x < y
        }
        return a.size < b.size
    }

    private fun kucuk(s: String) = buildString(s.length) { s.forEach { append(if (it in 'A'..'Z') it + 32 else it) } }
}
