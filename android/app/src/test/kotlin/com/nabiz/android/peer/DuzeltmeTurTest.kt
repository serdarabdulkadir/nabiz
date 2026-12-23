package com.nabiz.android.peer

import com.nabiz.android.service.MacDugmeKurali
import com.nabiz.android.ui.kumanda.DeltaBirlestirici
import com.nabiz.android.ui.kumanda.Jest
import com.nabiz.android.ui.kumanda.KumandaEsleme
import com.nabiz.android.ui.mac.GoruntuAlani
import com.nabiz.android.ui.mac.KonumBirlestirici
import com.nabiz.android.ui.mac.MutlakEsleme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Duzeltme turu (2026-11-27): kumanda uctan uca, mutlak kumanda, onizleme mesajlari, Mac durum dugmeleri tablosu. */
class DuzeltmeTurTest {
    private fun fixtureOrnekleri(): List<Map<*, *>> {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/messages.json")
            if (f.isFile) return ((PeerJson.parse(f.readText()) as Map<*, *>)["ornekler"] as? List<*>).orEmpty().mapNotNull { (it as? Map<*, *>)?.get("json") as? Map<*, *> }
            dir = dir.parentFile
        }
        return emptyList()
    }

    private fun norm(v: Any?): Any? = when (v) {
        is Number -> v.toDouble()
        is Map<*, *> -> v.entries.associate { (it.key as String) to norm(it.value) }
        is List<*> -> v.map { norm(it) }
        else -> v
    }

    private val yerel = listOf(
        mapOf("t" to "kumanda.mutlak", "x" to 0.25, "y" to 0.75, "tik" to "sol"),
        mapOf("t" to "kumanda.mutlak", "x" to 0.5, "y" to 0.5, "basili" to true),
        mapOf("t" to "kumanda.mutlak", "x" to 0.1, "y" to 0.9),
        mapOf("t" to "macdosya.onizle", "yol" to "Pictures/Tatil/deniz.jpg", "en" to 2048L),
        mapOf("t" to "macdosya.onizleme", "yol" to "Documents/rapor.pdf", "jpeg" to "/9j/4AAQ", "w" to 1448L, "h" to 2048L, "tur" to "application/pdf", "sayfa" to 3L),
    )

    @Test fun yeniTiplerKodlaCoz() {
        val tipler = setOf("kumanda.mutlak", "macdosya.onizle", "macdosya.onizleme")
        val ortak = fixtureOrnekleri().filter { it["t"] in tipler }
        for (j in yerel + ortak) {
            val m = PeerCodec.decode(PeerJson.write(j))
            assertFalse("bilinmeyen: ${j["t"]}", m is PeerMessage.Unknown)
            assertEquals(norm(j), norm(PeerJson.parse(PeerCodec.encode(m))))
        }
    }

    // --- 1: telefonun kumanda mesajlari sifreli oturumdan Mac'e gercekten ulasiyor mu ---
    private class Yan(role: PeerRole, name: String, key: Pair<ByteArray, ByteArray>, seed: Int) {
        val events = ArrayList<PeerEvent>()
        val session = PeerSession(
            role, P256.privateKeyFromRaw(key.first), key.second, name, null, ByteArray(16) { (seed + it).toByte() },
            PeerMessage.Hello(name, "1", 1, "id-$name", if (role == PeerRole.MAC) "mac" else "android"),
        )
        fun out(): List<ByteArray> = events.filterIsInstance<PeerEvent.Send>().map { it.bytes }.also { events.removeAll { e -> e is PeerEvent.Send } }
    }

    private fun pompala(a: Yan, b: Yan) = repeat(6) {
        for (x in a.out()) b.events += b.session.receive(x)
        for (x in b.out()) a.events += a.session.receive(x)
    }

    @Test fun kumandaMesajlariMaceUlasir() {
        val mac = Yan(PeerRole.MAC, "Mac", P256.generate(), 0x10)
        val tel = Yan(PeerRole.TELEFON, "Tel", P256.generate(), 0x20)
        mac.events += mac.session.start(); tel.events += tel.session.start()
        pompala(mac, tel)
        mac.events += mac.session.confirmSas(true); tel.events += tel.session.confirmSas(true)
        pompala(mac, tel)
        assertEquals(PeerSession.Phase.READY, tel.session.phase)
        mac.events.clear()

        // Touchpad akisi: tasima birlestiriciden, tik/surukleme dogrudan, klavye metin farki, mutlak kumanda.
        val b = DeltaBirlestirici(60)
        b.tasi(4f, -2f); b.tasi(6f, 1f); b.kaydir(0f, 30f)
        val gonderilen = ArrayList<PeerMessage>()
        gonderilen += b.bosalt(1_000L)
        gonderilen += KumandaEsleme.mesaj(Jest.Dokun(1))
        gonderilen += KumandaEsleme.mesaj(Jest.Dokun(2))
        gonderilen += KumandaEsleme.mesaj(Jest.CiftDokun)
        gonderilen += KumandaEsleme.mesaj(Jest.SurukleBasla)
        gonderilen += KumandaEsleme.mesaj(Jest.SurukleBitir)
        gonderilen += KumandaEsleme.metinFarki("", "Merhaba\n")
        gonderilen += MutlakEsleme.dokun(0.25, 0.75)
        gonderilen += PeerMessage.MedyaKomut("degistir")
        assertEquals(2, gonderilen.count { it is KumandaFare || it is KumandaKaydir })
        for (m in gonderilen) tel.events += tel.session.send(m)
        pompala(tel, mac)
        val alinan = mac.events.filterIsInstance<PeerEvent.Received>().map { it.message }
        assertEquals(gonderilen, alinan)
        val fare = alinan.first() as KumandaFare
        assertTrue(fare.dx > 10.0 && fare.dy < 0.0)
    }

    @Test fun birlestiriciOlayYutmaz() {
        val b = DeltaBirlestirici(60)
        var toplam = 0.0
        var t = 0L
        repeat(100) { b.tasi(1f, 0f); t += 5; b.bosalt(t).forEach { toplam += (it as KumandaFare).dx } }
        t += 100; b.bosalt(t).forEach { toplam += (it as KumandaFare).dx }
        assertTrue(b.bos)
        assertTrue("tasima kayboldu: $toplam", toplam >= 100.0)
    }

    // --- 3: letterbox ve yakinlastirma hesabi ---
    @Test fun goruntuAlaniVeKoordinat() {
        // 1000x1000 kutu, 16:10 resim: yukari / asagi 187.5 px pay.
        val a = GoruntuAlani.sigdir(1000f, 1000f, 1600f, 1000f)
        assertEquals(0f, a.sol, 0.01f); assertEquals(187.5f, a.ust, 0.01f); assertEquals(625f, a.boy, 0.01f)
        assertNull(a.normalize(500f, 100f, 1000f, 1000f))               // pay icinde
        val (x, y) = a.normalize(250f, 187.5f + 625f * 0.8f, 1000f, 1000f)!!
        assertEquals(0.25, x, 1e-4); assertEquals(0.8, y, 1e-4)
        // 2x yakinlastirmada merkez ayni noktaya, kenar yarisina gelir.
        val (x2, y2) = a.normalize(500f, 500f, 1000f, 1000f, olcek = 2f)!!
        assertEquals(0.5, x2, 1e-4); assertEquals(0.5, y2, 1e-4)
        val (x3, _) = a.normalize(0f, 500f, 1000f, 1000f, olcek = 2f)!!
        assertEquals(0.25, x3, 1e-4)
        // Dikey telefon kutusu: yana pay.
        val d = GoruntuAlani.sigdir(400f, 800f, 1600f, 1000f)
        assertEquals(250f, d.boy, 0.01f); assertEquals(275f, d.ust, 0.01f)
    }

    @Test fun konumBirlestiriciSonKonumuYollar() {
        val k = KonumBirlestirici(60)
        k.tasi(0.1, 0.1); assertEquals(KumandaMutlak(0.1, 0.1, basili = true), k.bosalt(1_000L, true))
        k.tasi(0.2, 0.2); assertNull(k.bosalt(1_005L, true)); k.tasi(0.3, 0.3)
        assertEquals(KumandaMutlak(0.3, 0.3, basili = true), k.kalan(true))
        assertNull(k.kalan(true))
    }

    // --- 5: tek kural tablosu ---
    private fun ms(kilitli: Boolean = false, ekranKapali: Boolean = false, uyku: Boolean = false) = PeerMessage.MacState(kilitli, ekranKapali, uyku)

    @Test fun macDugmeTablosu() {
        assertEquals(listOf("kilitle", "uyut"), MacDugmeKurali.hesapla(true, ms()).eylemler)
        assertEquals(listOf("uyut"), MacDugmeKurali.hesapla(true, ms(kilitli = true)).eylemler)
        assertEquals(listOf("uyandir"), MacDugmeKurali.hesapla(true, ms(ekranKapali = true)).eylemler)
        assertEquals(listOf("uyandir"), MacDugmeKurali.hesapla(true, ms(kilitli = true, ekranKapali = true)).eylemler)
        assertEquals(listOf("uyandir"), MacDugmeKurali.hesapla(true, ms(uyku = true)).eylemler)
        val kopuk = MacDugmeKurali.hesapla(false, ms(uyku = true), sonDurumUyku = true)
        assertTrue(kopuk.eylemler.isEmpty()); assertTrue(kopuk.uykuMetni)
        assertFalse(MacDugmeKurali.hesapla(false, null).uykuMetni)
        // Bildirim karti ayni tabloyu kullanir: Uyut'tan sonra (ekran kapali) Uyut yerinde kalmaz.
        val st = LinkState(phase = LinkPhase.READY, macState = ms(ekranKapali = true))
        assertEquals(listOf("uyandir"), com.nabiz.android.service.MacCardModel.actionsFor(st).map { it.eylem })
        assertEquals(listOf("Uyandır"), com.nabiz.android.service.MacCardModel.actionsFor(st).map { it.label })
    }

    @Test fun bekliyorDurumu() {
        assertTrue(MacDugmeKurali.bekliyor(1_000, 2_000, null))
        assertFalse(MacDugmeKurali.bekliyor(1_000, 6_001, null))
        assertFalse(MacDugmeKurali.bekliyor(1_000, 2_000, 1_500))
        assertTrue(MacDugmeKurali.bekliyor(1_000, 2_000, 500))
    }
}
