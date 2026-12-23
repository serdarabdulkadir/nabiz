package com.nabiz.android.dil

import com.nabiz.android.ui.AiFormat
import com.nabiz.android.ui.Format
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/** docs/ceviri.md denetimleri: kaynaktaki her t("...") anahtari tabloda, yer tutucular uyumlu, t() disinda Turkce metin yok. */
class CeviriTest {
    @After fun geri() { Ceviri.dil = "tr" }

    private data class Lit(val body: String, val start: Int, val triple: Boolean)

    /** Kotlin dize sabitlerini (yorumlar ve karakter sabitleri atlanarak) cikarir. */
    private fun lits(src: String): List<Lit> {
        val out = ArrayList<Lit>(); var i = 0; val n = src.length
        while (i < n) {
            val c = src[i]
            when {
                src.startsWith("//", i) -> { val j = src.indexOf('\n', i); i = if (j < 0) n else j }
                src.startsWith("/*", i) -> { val j = src.indexOf("*/", i); i = if (j < 0) n else j + 2 }
                src.startsWith("\"\"\"", i) -> { val j = src.indexOf("\"\"\"", i + 3); out += Lit(src.substring(i + 3, j), i, true); i = j + 3 }
                c == '\'' -> i += if (src[i + 1] == '\\') (if (src[i + 2] == 'u') 8 else 4) else 3
                c == '"' -> {
                    var j = i + 1
                    while (true) {
                        val d = src[j]
                        if (d == '\\') { j += 2; continue }
                        if (d == '$' && src[j + 1] == '{') {
                            var k = j + 2; var dep = 1
                            while (dep > 0) {
                                when (src[k]) {
                                    '{' -> dep++
                                    '}' -> dep--
                                    '"' -> { k++; while (src[k] != '"') { if (src[k] == '\\') k++; k++ } }
                                }
                                k++
                            }
                            j = k; continue
                        }
                        if (d == '"') break
                        j++
                    }
                    out += Lit(src.substring(i + 1, j), i, false); i = j + 1
                }
                else -> i++
            }
        }
        return out
    }

    private val kaynak: List<Pair<String, String>> by lazy {
        val kok = File("src/main/kotlin")
        assertTrue("kaynak dizini yok: ${kok.absolutePath}", kok.isDirectory)
        kok.walkTopDown().filter { it.isFile && it.extension == "kt" && it.name != "EnMetin.kt" }
            .map { it.relativeTo(kok).path to it.readText() }.toList()
    }

    private val sarmal = Regex("(?<![A-Za-z0-9_])tk?\\($")
    private val yerTutucu = Regex("%(\\d)\\\\\\$[sd]|%(\\d)\\$[sd]")

    private fun anahtarlar(): Map<String, MutableList<String>> {
        val m = HashMap<String, MutableList<String>>()
        for ((f, s) in kaynak) for (l in lits(s)) {
            if (!l.triple && sarmal.containsMatchIn(s.substring(maxOf(0, l.start - 4), l.start))) m.getOrPut(cozum(l.body)) { ArrayList() } += f
        }
        return m
    }

    private fun cozum(k: String) = k.replace("\\\"", "\"").replace("\\$", "$")
    private fun yt(s: String) = yerTutucu.findAll(s).map { (it.groupValues[1].ifEmpty { it.groupValues[2] }) }.toSet()

    @Test fun kaynaktakiHerAnahtarTablodaVar() {
        val tablo = EnMetin.tablo
        val eksik = anahtarlar().keys.filter { it.isNotBlank() && it !in tablo }
        assertTrue("Tabloda olmayan anahtarlar: $eksik", eksik.isEmpty())
    }

    @Test fun tablodaKullanilmayanAnahtarYok() {
        val kullanilan = anahtarlar().keys
        val fazla = EnMetin.tablo.keys.filter { it !in kullanilan }
        assertTrue("Kaynakta kullanilmayan tablo girisleri: $fazla", fazla.isEmpty())
    }

    @Test fun yerTutuculariUyumlu() {
        for ((k, v) in EnMetin.tablo) {
            val trYt = yt(k); val enYt = yt(v)
            assertTrue("Yer tutucu uyusmuyor: '$k' -> '$v'", trYt.containsAll(enYt))
        }
    }

    @Test fun tDisindaTurkceMetinYok() {
        val izinli = setOf("Nabız", "Pictures/Nabız", "Movies/Nabız", "Download/Nabız", "Türkçe")
        val turkce = Regex("[çğıöşüÇĞİÖŞÜ]")
        val bulunan = ArrayList<String>()
        for ((f, s) in kaynak) for (l in lits(s)) {
            if (l.triple || !turkce.containsMatchIn(l.body)) continue
            if (sarmal.containsMatchIn(s.substring(maxOf(0, l.start - 4), l.start))) continue
            if (l.body in izinli || l.body.startsWith("@£")) continue
            // Dosya adi (galeri) ve baska bir t() cagrisini iceren sablonlar.
            if (l.body.startsWith("Mac ekranı \${") || l.body.contains("t(\"")) continue
            bulunan += "$f: ${l.body.take(60)}"
        }
        assertTrue("t() disinda Turkce metin: $bulunan", bulunan.isEmpty())
    }

    @Test fun turkceTablosuzAyniDonerIngilizceTablodan() {
        Ceviri.dil = "tr"
        assertEquals("Ayarlar", t("Ayarlar"))
        Ceviri.dil = "en"
        assertEquals("Settings", t("Ayarlar"))
        assertEquals("Bilinmeyen metin", t("Bilinmeyen metin"))   // tabloda yok: Turkceye duser
    }

    @Test fun biçimlemeDilinYerelAyariylaYapilir() {
        Ceviri.dil = "tr"
        assertEquals("%45", Ceviri.yuzde(45)); assertEquals("1,5", Ceviri.ondalik(1.5))
        assertEquals("3 dosya", Ceviri.dosya(3)); assertEquals("1 dosya", Ceviri.dosya(1))
        Ceviri.dil = "en"
        assertEquals("45%", Ceviri.yuzde(45)); assertEquals("1.5", Ceviri.ondalik(1.5))
        assertEquals("3 files", Ceviri.dosya(3)); assertEquals("1 file", Ceviri.dosya(1))
        assertEquals("Battery 44.2°C.", t("Pil %1\$s°C.", Ceviri.ondalik(44.2)))
    }

    @Test fun sureBicimleriIkiDilde() {
        Ceviri.dil = "tr"
        assertEquals("2g 3sa", Format.uptime(2 * 86400L + 3 * 3600)); assertEquals("2 sa 10 dk", AiFormat.remaining(7800))
        Ceviri.dil = "en"
        assertEquals("2d 3h", Format.uptime(2 * 86400L + 3 * 3600)); assertEquals("2 h 10 min", AiFormat.remaining(7800))
        assertEquals("Less than 1 min", AiFormat.remaining(20))
    }

    @Test fun cihazDiliTurkceDegilseIngilizce() {
        assertEquals("tr", Ceviri.dilKodu("tr")); assertEquals("tr", Ceviri.dilKodu("TR"))
        assertEquals("en", Ceviri.dilKodu("de")); assertEquals("en", Ceviri.dilKodu("en")); assertEquals("en", Ceviri.dilKodu(null))
    }

    @Test fun ayarAramasiIkiDildeBulur() {
        val sonuc = { q: String -> com.nabiz.android.ui.SettingsSearch.filter(com.nabiz.android.ui.SettingsSearch.all, q).map { it.id } }
        Ceviri.dil = "en"
        assertTrue("Ingilizce metinle bulunmadi", "p_kisi" in sonuc("contacts"))
        assertTrue("Turkce metinle bulunmadi", "p_kisi" in sonuc("kisiler"))
        Ceviri.dil = "tr"
        assertTrue("p_kisi" in sonuc("contacts")); assertTrue("p_kisi" in sonuc("kişiler"))
        if (false) fail()
    }
}
