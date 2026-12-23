package com.nabiz.android.dosya

import com.nabiz.android.peer.DosyaOge
import java.text.Collator
import java.util.Locale

/** Bolum 23.2: "Mac'in dosyalari" ekraninin saf mantigi (suzme, siralama, yol cubugu, onbellek). JVM testli. */
object MacDosyaMantik {
    private val TR = Locale.forLanguageTag("tr")
    const val ISTEK_PENCERESI_MS = 60_000L
    const val SAYFA = 200
    /** Tek klasorde en cok bu kadar oge yuklenir (fazlasi icin ekranda not). */
    const val EN_COK_OGE = 2_000

    enum class Siralama { AD, TARIH, BOYUT }

    /** Bulundugu klasorde ada gore suzme (Turkce buyuk/kucuk harf duyarsiz; bos sorgu = hepsi). */
    fun suz(ogeler: List<DosyaOge>, sorgu: String): List<DosyaOge> {
        val q = sorgu.trim().lowercase(TR)
        if (q.isEmpty()) return ogeler
        return ogeler.filter { it.ad.lowercase(TR).contains(q) }
    }

    /** Klasorler her zaman once. AD: yerel (tr) karsilastirma; TARIH / BOYUT: yeniden eskiye / buyukten kucuge, esitlikte ad. */
    fun sirala(ogeler: List<DosyaOge>, mod: Siralama): List<DosyaOge> {
        val col = Collator.getInstance(TR).apply { strength = Collator.SECONDARY }
        val ad = Comparator<DosyaOge> { a, b -> col.compare(a.ad, b.ad) }
        val ikincil = when (mod) {
            Siralama.AD -> ad
            Siralama.TARIH -> compareByDescending<DosyaOge> { it.degisme }.then(ad)
            Siralama.BOYUT -> compareByDescending<DosyaOge> { it.boyut ?: -1L }.then(ad)
        }
        return ogeler.sortedWith(compareBy<DosyaOge> { !it.klasor }.then(ikincil))
    }

    /** Yol cubugu: (gorunen ad, goreli yol). Ilk oge kok ("" yolu). */
    fun yolCubugu(yol: String, kokAdi: String): List<Pair<String, String>> {
        val parcalar = yol.split('/').filter { it.isNotEmpty() }
        val out = ArrayList<Pair<String, String>>(parcalar.size + 1)
        out += kokAdi to ""
        parcalar.forEachIndexed { i, p -> out += p to parcalar.take(i + 1).joinToString("/") }
        return out
    }

    fun birlestir(yol: String, ad: String): String = if (yol.isEmpty()) ad else "$yol/$ad"

    /** Ust klasor; kokte null. */
    fun ust(yol: String): String? {
        if (yol.isEmpty()) return null
        val i = yol.lastIndexOf('/')
        return if (i < 0) "" else yol.substring(0, i)
    }

    /** Kucuk resim istenecek mi (gorsel, video, PDF). */
    fun kucukUygun(o: DosyaOge): Boolean {
        if (o.klasor) return false
        val t = o.tur ?: return false
        return t.startsWith("image/") || t.startsWith("video/") || t == "application/pdf"
    }

    /** Telefonun kendi istegi sonrasi `oto:"istek"` teklifi kabul penceresi. */
    fun istekGecerli(simdiMs: Long, istekMs: Long): Boolean = istekMs > 0 && simdiMs - istekMs in 0..ISTEK_PENCERESI_MS

    /** Sonraki sayfa istenmeli mi: son degil ve sinir asilmadi. */
    fun sonrakiOfset(yuklenen: Int, son: Boolean): Int? = if (son || yuklenen >= EN_COK_OGE) null else yuklenen
}

/** Bellekte kucuk resim onbellegi (erisim sirali LRU, oge sayisiyla sinirli). Diske yazilmaz. */
class KucukOnbellek<V>(private val enCok: Int = 300) {
    private val map = object : LinkedHashMap<String, V>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, V>?) = size > enCok
    }

    @Synchronized fun al(k: String): V? = map[k]
    @Synchronized fun koy(k: String, v: V) { map[k] = v }
    @Synchronized fun var_(k: String): Boolean = map.containsKey(k)
    @Synchronized fun boyut(): Int = map.size
    @Synchronized fun temizle() = map.clear()
}
