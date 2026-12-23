package com.nabiz.android.peer

import com.nabiz.android.alerts.AlertEngine
import com.nabiz.android.alerts.AlertRule
import com.nabiz.android.alerts.AlertState
import com.nabiz.android.alerts.RuleConfig
import com.nabiz.android.alerts.SarjSiniri
import com.nabiz.android.alerts.Subject
import com.nabiz.android.dosya.KucukOnbellek
import com.nabiz.android.dosya.MacDosyaMantik
import com.nabiz.android.notif.MacBildirimKurali
import com.nabiz.android.widget.WidgetKisitlayici
import com.nabiz.android.widget.WidgetVeri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Bolum 23: ornekler docs/fixtures/messages.json'dan (Mac ile ortak); yoksa ayni alan adlariyla yerel ornek. */
class Dalga3bTest {
    private fun fixture(): Map<*, *>? {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/messages.json")
            if (f.isFile) return PeerJson.parse(f.readText()) as Map<*, *>
            dir = dir.parentFile
        }
        return null
    }

    private val tipler = setOf("mac.notif", "macdosya.liste", "macdosya.sayfa", "macdosya.iste", "macdosya.kucuk", "ekran.iste", "ekran.goruntu", "konum.iste", "konum")

    private val yerel: List<Map<String, Any?>> = listOf(
        mapOf("t" to "mac.notif", "anahtar" to "4812", "uygulama" to "Mesajlar", "paket" to "com.apple.MobileSMS", "baslik" to "Ayşe", "alt" to "iMessage", "metin" to "Akşam?", "zaman" to 1795000000L),
        mapOf("t" to "macdosya.liste", "id" to 61L, "yol" to "Documents", "ofset" to 0L, "adet" to 200L),
        mapOf("t" to "macdosya.sayfa", "id" to 61L, "yol" to "Documents", "ofset" to 0L, "toplam" to 1L, "son" to true,
            "ogeler" to listOf(mapOf("ad" to "rapor.pdf", "klasor" to false, "boyut" to 482113L, "degisme" to 1794990000L, "tur" to "application/pdf"))),
        mapOf("t" to "macdosya.iste", "yollar" to listOf("Documents/rapor.pdf")),
        mapOf("t" to "macdosya.kucuk", "yol" to "a.jpg", "jpeg" to "/9j/"),
        mapOf("t" to "ekran.iste", "id" to 71L, "en" to 1280L, "kalite" to 0.7),
        mapOf("t" to "ekran.goruntu", "id" to 71L, "jpeg" to "/9j/", "w" to 1280L, "h" to 800L, "zaman" to 1795000100L),
        mapOf("t" to "konum.iste", "id" to 81L),
        mapOf("t" to "konum", "id" to 81L, "lat" to 41.0082, "lon" to 28.9784, "dogruluk" to 12.5, "zaman" to 1795000200L, "pil" to 64L),
    )

    private fun norm(v: Any?): Any? = when (v) {
        is Number -> v.toDouble()
        is Map<*, *> -> v.entries.associate { (it.key as String) to norm(it.value) }
        is List<*> -> v.map { norm(it) }
        else -> v
    }

    private fun ornekler(): List<Map<*, *>> {
        val ortak = (fixture()?.get("ornekler") as? List<*>).orEmpty()
            .mapNotNull { (it as? Map<*, *>)?.get("json") as? Map<*, *> }.filter { it["t"] in tipler }
        return ortak.ifEmpty { yerel }
    }

    @Test fun herOrnekKodlaCoz() {
        val l = ornekler() + yerel
        assertTrue(l.map { it["t"] }.toSet().containsAll(tipler))
        for (j in l) {
            val m = PeerCodec.decode(PeerJson.write(j))
            assertTrue("bilinmeyen: ${j["t"]}", m is Dalga3bMessage)
            assertEquals("ornek ${j["t"]}", norm(j), norm(PeerJson.parse(PeerCodec.encode(m))))
        }
    }

    @Test fun alanlar() {
        val k = PeerCodec.decode(PeerJson.write(yerel[8])) as Konum
        assertEquals(41.0082, k.lat, 1e-9); assertEquals(64, k.pil); assertEquals(81L, k.id)
        val pilsiz = PeerJson.parse(PeerCodec.encode(Konum(1.0, 2.0, 30.0, 5))) as Map<*, *>
        assertFalse(pilsiz.containsKey("pil"))
        val e = PeerJson.parse(PeerCodec.encode(EkranIste())) as Map<*, *>
        assertEquals(setOf("t"), e.keys)
        // Fixture'daki izin_yok hatasi Err olarak cozulur (ekranda istek id'siyle eslesir).
        val err = PeerCodec.decode("{\"t\":\"error\",\"id\":61,\"kod\":\"izin_yok\",\"mesaj\":\"macdosya\"}") as PeerMessage.Err
        assertEquals("izin_yok", err.kod); assertEquals(61L, err.id)
    }

    @Test fun macBildirimKurali() {
        val m = PeerCodec.decode(PeerJson.write(yerel[0])) as MacNotif
        assertEquals("Mesajlar" to "Ayşe · iMessage · Akşam?", MacBildirimKurali.icerik(m))
        assertEquals(MacBildirimKurali.id("4812"), MacBildirimKurali.id("4812"))
        assertNull(MacBildirimKurali.icerik(m.copy(baslik = " ", alt = null, metin = "")))
        assertEquals("mac.com.apple.MobileSMS", MacBildirimKurali.grup(m.paket))
    }

    // --- 23.2 dosya suzme / siralama ---
    private fun o(ad: String, klasor: Boolean = false, boyut: Long? = null, t: Long = 0) = DosyaOge(ad, klasor, boyut, t)

    @Test fun suzmeTurkceHarf() {
        val l = listOf(o("İzmir.jpg"), o("Işık.txt"), o("rapor.pdf"), o("Fotoğraflar", true))
        assertEquals(listOf("İzmir.jpg"), MacDosyaMantik.suz(l, "izm").map { it.ad })
        assertEquals(listOf("Işık.txt"), MacDosyaMantik.suz(l, "ışı").map { it.ad })
        assertEquals(4, MacDosyaMantik.suz(l, "  ").size)
        assertTrue(MacDosyaMantik.suz(l, "yok").isEmpty())
    }

    @Test fun siralamaKlasorlerOnce() {
        val l = listOf(o("b.txt", boyut = 10, t = 5), o("Zeta", true, t = 1), o("a.txt", boyut = 99, t = 3), o("Alfa", true, t = 9), o("ç.txt", boyut = 50, t = 7))
        assertEquals(listOf("Alfa", "Zeta", "a.txt", "b.txt", "ç.txt"), MacDosyaMantik.sirala(l, MacDosyaMantik.Siralama.AD).map { it.ad })
        assertEquals(listOf("Alfa", "Zeta", "ç.txt", "b.txt", "a.txt"), MacDosyaMantik.sirala(l, MacDosyaMantik.Siralama.TARIH).map { it.ad })
        assertEquals(listOf("Alfa", "Zeta", "a.txt", "ç.txt", "b.txt"), MacDosyaMantik.sirala(l, MacDosyaMantik.Siralama.BOYUT).map { it.ad })
    }

    @Test fun yolCubuguVeIstek() {
        assertEquals(listOf("Mac" to "", "Documents" to "Documents", "Projeler" to "Documents/Projeler"), MacDosyaMantik.yolCubugu("Documents/Projeler", "Mac"))
        assertEquals("Documents", MacDosyaMantik.ust("Documents/Projeler")); assertEquals("", MacDosyaMantik.ust("Documents")); assertNull(MacDosyaMantik.ust(""))
        assertEquals("a/b", MacDosyaMantik.birlestir("a", "b")); assertEquals("b", MacDosyaMantik.birlestir("", "b"))
        assertTrue(MacDosyaMantik.istekGecerli(70_000, 20_000)); assertFalse(MacDosyaMantik.istekGecerli(90_000, 20_000)); assertFalse(MacDosyaMantik.istekGecerli(5, 0))
        assertEquals(200, MacDosyaMantik.sonrakiOfset(200, false)); assertNull(MacDosyaMantik.sonrakiOfset(200, true)); assertNull(MacDosyaMantik.sonrakiOfset(2000, false))
        assertTrue(MacDosyaMantik.kucukUygun(DosyaOge("a.jpg", false, tur = "image/jpeg"))); assertFalse(MacDosyaMantik.kucukUygun(o("x", true)))
        val c = KucukOnbellek<Int>(2); c.koy("a", 1); c.koy("b", 2); c.al("a"); c.koy("c", 3)
        assertTrue(c.var_("a")); assertFalse(c.var_("b")); assertEquals(2, c.boyut())
    }

    // --- 23.5 sarj siniri histerezisi ---
    private class Durum : AlertState {
        val son = HashMap<String, Long>(); val akt = HashMap<String, Boolean>()
        override fun son(rule: AlertRule, s: Subject) = son[rule.id + s.key] ?: 0L
        override fun setSon(rule: AlertRule, s: Subject, epochSec: Long) { son[rule.id + s.key] = epochSec }
        override fun aktif(rule: AlertRule, s: Subject) = akt[rule.id + s.key] ?: false
        override fun setAktif(rule: AlertRule, s: Subject, v: Boolean) { akt[rule.id + s.key] = v }
    }

    @Test fun sarjSiniriBirKezVeSifirlama() {
        val e = AlertEngine({ r, s -> if (r == AlertRule.SARJ_SINIRI) RuleConfig(true, 80, 0) else r.defaults(s).copy(on = false) }, Durum())
        fun ev(level: Int, ch: Boolean, t: Long) = e.evaluate(Subject.TELEFON, Snapshot(0, battery = BatteryStats(level, ch)), t, t, "Telefon")
        val h = 60 * 60_000L
        var t = 10 * h
        assertTrue(ev(79, true, t).isEmpty())
        val f = ev(80, true, t + 1000)
        assertEquals(listOf(AlertRule.SARJ_SINIRI), f.map { it.rule })
        assertEquals("Şarj %80 · Pil ömrü için çıkarabilirsiniz.", f[0].text)
        t += h
        assertTrue(ev(85, true, t).isEmpty())          // bir kez
        assertTrue(ev(78, false, t + h).isEmpty())     // fis cikti ama %5 dusmedi
        assertTrue(ev(80, true, t + 2 * h).isEmpty())  // yeniden takildi: hala kurulmadi
        assertTrue(ev(75, false, t + 3 * h).isEmpty()) // esik-5: sifirlandi
        assertEquals(1, ev(80, true, t + 4 * h).size)  // yeniden bildirir
        assertEquals(true to false, SarjSiniri.oku(80, true, 80)); assertEquals(false to true, SarjSiniri.oku(75, false, 80))
        assertEquals(false to false, SarjSiniri.oku(76, false, 80))
        assertEquals(50..100, AlertRule.SARJ_SINIRI.esikRange(Subject.TELEFON))
        assertFalse(AlertRule.SARJ_SINIRI.defaults(Subject.TELEFON).on)
        assertEquals(80, AlertRule.SARJ_SINIRI.defaults(Subject.TELEFON).esik)
    }

    // --- Kamera yonu (dalga 3a duzeltmesi) ---
    @Test fun kameraYonHesabi() {
        assertEquals(90 to false, KameraYon.hesap(90, 0, on = false))   // arka, dikey
        assertEquals(0 to false, KameraYon.hesap(90, 90, on = false))   // arka, saga yatik
        assertEquals(180 to false, KameraYon.hesap(90, 270, on = false))
        assertEquals(270 to true, KameraYon.hesap(270, 0, on = true))   // on, dikey, aynali
        assertEquals(0 to true, KameraYon.hesap(270, 90, on = true))
        assertEquals(0, KameraYon.yuvarla(10, 90)); assertEquals(90, KameraYon.yuvarla(80, 0)); assertEquals(0, KameraYon.yuvarla(350, 0))
        assertEquals(270, KameraYon.yuvarla(-1, 270))
        val j = KameraFraming.parse(KameraFraming.jsonPlain(KameraFraming.yon(90, true))) as KameraFrame.Json
        assertEquals(mapOf("t" to "yon", "derece" to 90L, "ayna" to true), PeerJson.parse(j.text))
    }

    // --- Widget ---
    @Test fun widgetVeriVeKisit() {
        val st = LinkState(phase = LinkPhase.READY, macName = "MacBook", macSnap = Snapshot(0, cpu = CpuStats(37), mem = MemStats(8, 16), battery = BatteryStats(64, true)))
        assertEquals(WidgetVeri(true, "MacBook", 64, true, 37, 50), WidgetVeri.from(st))
        assertEquals(WidgetVeri(false, "MacBook"), WidgetVeri.from(st.copy(phase = LinkPhase.SEARCHING)))
        assertEquals("--", WidgetVeri.yuzde(null))
        val k = WidgetKisitlayici()
        assertEquals(0L, k.bekleme(1_000_000)); k.yenilendi(1_000_000)
        assertEquals(60_000L, k.bekleme(1_000_000)); assertEquals(30_000L, k.bekleme(1_030_000)); assertEquals(0L, k.bekleme(1_061_000))
    }
}
