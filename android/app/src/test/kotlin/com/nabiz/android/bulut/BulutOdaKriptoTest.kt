package com.nabiz.android.bulut

import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerJson
import com.nabiz.android.peer.hexToBytes
import com.nabiz.android.peer.toHexLower
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/** web/test/vektor.json (sayfa kriptosundan uretilir): Kotlin ayni ciktiyi vermeli (docs/protokol.md bolum 16). */
class BulutOdaKriptoTest {
    private val v: Map<*, *> by lazy {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "web/test/vektor.json")
            if (f.isFile) return@lazy PeerJson.parse(f.readText()) as Map<*, *>
            dir = dir.parentFile
        }
        throw AssertionError("web/test/vektor.json bulunamadi")
    }
    private fun h(k: String) = hexToBytes(v[k] as String)

    @Test fun macler() {
        assertEquals(v["misafirMac"], BulutOdaKripto.misafirMac(h("k"), h("misafirPub")).toHexLower())
        assertEquals(v["hostMac"], BulutOdaKripto.hostMac(h("k"), h("misafirPub"), h("hostPub")).toHexLower())
        assertTrue(BulutOdaKripto.misafirMacDogru(h("k"), h("misafirPub"), h("misafirMac")))
        val bozuk = h("misafirMac").also { it[0] = (it[0].toInt() xor 1).toByte() }
        assertTrue(!BulutOdaKripto.misafirMacDogru(h("k"), h("misafirPub"), bozuk))
    }

    @Test fun anahtarIkiTarafta_vektorle_ayni() {
        val misafir = P256.privateKeyFromRaw(h("misafirOzel"))
        val host = P256.privateKeyFromRaw(h("hostOzel"))
        assertEquals(v["misafirPub"], P256.x963(P256.publicFromX963(h("misafirPub"))).toHexLower())
        val a = BulutOdaKripto.anahtar(misafir, h("hostPub"), h("k"))
        val b = BulutOdaKripto.anahtar(host, h("misafirPub"), h("k"))
        assertEquals(v["okm"], a.okm.toHexLower())
        assertEquals(v["okm"], b.okm.toHexLower())
        assertArrayEquals(a.gh, b.gh)
    }

    @Test fun paketler_vektorle_ayni() {
        val a = BulutOdaKripto.anahtar(P256.privateKeyFromRaw(h("hostOzel")), h("misafirPub"), h("k"))
        assertEquals(v["misafirPaket1"], BulutOdaKripto.muhurle(h("jsonIcerik"), a.gh, 1).toHexLower())
        assertEquals(v["hostPaket2"], BulutOdaKripto.muhurle(h("parcaIcerik"), a.hg, 2).toHexLower())
        val (s1, acik1) = BulutOdaKripto.ac(h("misafirPaket1"), a.gh, 0)
        assertEquals(1L, s1); assertArrayEquals(h("jsonIcerik"), acik1)
        val (s2, acik2) = BulutOdaKripto.ac(h("hostPaket2"), a.hg, 1)
        assertEquals(2L, s2); assertArrayEquals(h("parcaIcerik"), acik2)
    }

    @Test fun tekrarGeriSayacKisaVeBozukPaketReddedilir() {
        val a = BulutOdaKripto.anahtar(P256.privateKeyFromRaw(h("hostOzel")), h("misafirPub"), h("k"))
        val p = h("misafirPaket1")
        for (son in listOf(1L, 5L)) try { BulutOdaKripto.ac(p, a.gh, son); fail("sayac <= son kabul edildi") } catch (_: BulutOdaHata) { }
        try { BulutOdaKripto.ac(p.copyOf(23), a.gh, 0); fail() } catch (_: BulutOdaHata) { }
        val bozuk = p.copyOf().also { it[it.size - 1] = (it[it.size - 1].toInt() xor 1).toByte() }
        try { BulutOdaKripto.ac(bozuk, a.gh, 0); fail() } catch (_: BulutOdaHata) { }
        // Yanlis yon anahtari de cozulemez.
        try { BulutOdaKripto.ac(p, a.hg, 0); fail() } catch (_: BulutOdaHata) { }
    }

    @Test fun icerikCerceveleri_0x01_0x02() {
        val json = BulutOdaIcerik.Json("{\"t\":\"selam\",\"ua\":\"test\"}".toByteArray())
        assertEquals(v["jsonIcerik"], json.kodla().toHexLower())
        val parca = BulutOdaIcerik.Parca(7, 524288, byteArrayOf(1, 2, 3, 4, 5))
        assertEquals(v["parcaIcerik"], parca.kodla().toHexLower())
        val j = BulutOdaIcerik.coz(h("jsonIcerik")) as BulutOdaIcerik.Json
        assertEquals("{\"t\":\"selam\",\"ua\":\"test\"}", String(j.veri))
        val p = BulutOdaIcerik.coz(h("parcaIcerik")) as BulutOdaIcerik.Parca
        assertEquals(7L, p.fid); assertEquals(524288L, p.ofset); assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5), p.bayt)
        assertNull(BulutOdaIcerik.coz(ByteArray(0)))
        assertNull(BulutOdaIcerik.coz(byteArrayOf(3, 1)))               // bilinmeyen tur
        assertNull(BulutOdaIcerik.coz(ByteArray(12).also { it[0] = 2 })) // kisa parca basligi
        assertNull(BulutOdaIcerik.coz(ByteArray(13 + BulutOdaSabit.PARCA + 1).also { it[0] = 2 })) // 512 KiB asimi
    }

    @Test fun roleCercevesi() {
        val f = BulutOdaRole.hostCercevesi(0xFFFF_FFFFL, byteArrayOf(9))
        assertArrayEquals(byteArrayOf(-1, -1, -1, -1, 9), f)
        val (no, yuk) = BulutOdaRole.misafirCercevesiCoz(byteArrayOf(0, 0, 1, 2, 7, 8))!!
        assertEquals(258L, no); assertArrayEquals(byteArrayOf(7, 8), yuk)
        assertNull(BulutOdaRole.misafirCercevesiCoz(byteArrayOf(1, 2, 3)))
    }

    @Test fun adresVeKimlikler() {
        val k = ByteArray(32) { it.toByte() }
        assertEquals("https://s.dev/#o=ODA&k=AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8", BulutOdaLink.sayfa("https://s.dev/", "ODA", k))
        assertEquals("wss://s.dev/ws/ODA?r=h", BulutOdaLink.hostWs("https://s.dev", "ODA"))
        assertEquals("nabiz.TOK", BulutOdaLink.hostProtokol("TOK"))
        assertNull(BulutOdaLink.hostWs("s.dev", "ODA"))
        assertEquals(22, BulutOdaLink.yeniOdaId().length)
        assertEquals(43, BulutOdaLink.yeniToken().length)
        assertEquals("o-", BulutOdaHub.cid(h("misafirPub")).take(2))
        assertEquals(18, BulutOdaHub.cid(h("misafirPub")).length)
        assertEquals("iPhone · Safari", BulutOdaUA.tahmin("Mozilla/5.0 (iPhone; CPU) AppleWebKit Safari/604.1").first)
    }

    @Test fun qrUretilir() {
        val m = QrKod.uret("https://nabiz.nabiz-bulut-oda.workers.dev/#o=abc&k=def")
        assertTrue(m.boyut >= 21)
        assertTrue(m[0, 0] && m[6, 0] && m[0, 6])   // bulucu desen koseleri koyu
    }
}
