package com.nabiz.android.peer

import com.nabiz.android.ui.kumanda.DeltaBirlestirici
import com.nabiz.android.ui.kumanda.Jest
import com.nabiz.android.ui.kumanda.KumandaEsleme
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Bolum 22 (kamera, tarama, kumanda). Ornekler docs/fixtures/messages.json'dan (Mac ile ortak) okunur;
 * dosyada henuz yoksa ayni alan adlariyla yerel ornek kullanilir.
 */
class Dalga3MessageTest {
    private fun fixture(name: String): Map<*, *>? {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/$name")
            if (f.isFile) return PeerJson.parse(f.readText()) as Map<*, *>
            dir = dir.parentFile
        }
        return null
    }

    private val yerel: List<Map<String, Any?>> = listOf(
        mapOf("t" to "kamera.ac", "id" to 50L, "lens" to "arka", "boy" to 1080L, "fps" to 30L),
        mapOf("t" to "kamera.durum", "acik" to true, "lens" to "arka", "boy" to 1080L, "fps" to 30L, "port" to 47824L),
        mapOf("t" to "kamera.durum", "acik" to false, "hata" to "izin_yok"),
        mapOf("t" to "kamera.ayar", "zoom" to 2.5, "fener" to true, "odak" to mapOf("x" to 0.25, "y" to 0.75)),
        mapOf("t" to "kamera.ayar", "lens" to "on"),
        mapOf("t" to "kamera.kapat"),
        mapOf("t" to "kamera.foto", "istekId" to "f1"),
        mapOf("t" to "tara.iste"),
        mapOf("t" to "kumanda.fare", "dx" to 3.5, "dy" to -2.0),
        mapOf("t" to "kumanda.tik", "tus" to "sag"),
        mapOf("t" to "kumanda.tik", "tus" to "sol", "cift" to true),
        mapOf("t" to "kumanda.tik", "tus" to "sol", "basili" to false),
        mapOf("t" to "kumanda.kaydir", "dx" to 0.0, "dy" to 12.0),
        mapOf("t" to "kumanda.klavye", "metin" to "Merhaba"),
        mapOf("t" to "kumanda.klavye", "tus" to "sol", "ek" to listOf("cmd", "shift")),
        mapOf("t" to "kumanda.durum", "izin" to false),
    )

    private fun norm(v: Any?): Any? = when (v) {
        is Number -> v.toDouble()
        is Map<*, *> -> v.entries.associate { (it.key as String) to norm(it.value) }
        is List<*> -> v.map { norm(it) }
        else -> v
    }

    private val tipler = setOf("kamera.ac", "kamera.durum", "kamera.ayar", "kamera.kapat", "kamera.foto", "tara.iste",
        "kumanda.fare", "kumanda.tik", "kumanda.kaydir", "kumanda.klavye", "kumanda.durum")

    private fun ornekler(): List<Map<*, *>> {
        val ortak = (fixture("messages.json")?.get("ornekler") as? List<*>).orEmpty()
            .mapNotNull { (it as? Map<*, *>)?.get("json") as? Map<*, *> }
            .filter { it["t"] in tipler }
        return ortak.ifEmpty { yerel }
    }

    @Test fun herOrnekKodlaCoz() {
        for (j in ornekler()) {
            val m = PeerCodec.decode(PeerJson.write(j))
            assertTrue("bilinmeyen: ${j["t"]}", m is Dalga3Message)
            assertEquals("ornek ${j["t"]}", norm(j), norm(PeerJson.parse(PeerCodec.encode(m))))
        }
    }

    @Test fun yerelOrneklerAlanlari() {
        val a = PeerCodec.decode(PeerJson.write(yerel[0]))
        assertEquals(KameraAc("arka", 1080, 30, 50), a)
        val ayar = PeerCodec.decode(PeerJson.write(yerel[3])) as KameraAyar
        assertEquals(KameraOdak(0.25, 0.75), ayar.odak)
        assertEquals(true, ayar.fener)
        val k = PeerCodec.decode(PeerJson.write(yerel[14])) as KumandaKlavye
        assertEquals(listOf("cmd", "shift"), k.ek)
        // Yalniz verilen alan yazilir.
        val enc = PeerJson.parse(PeerCodec.encode(KumandaTik("sag"))) as Map<*, *>
        assertFalse(enc.containsKey("cift")); assertFalse(enc.containsKey("basili"))
    }

    // --- Kamera paketi ve anahtar ---

    @Test fun videoPaketi0x03() {
        val au = byteArrayOf(0, 0, 0, 1, 0x65, 0x11, 0x22)
        val p = KameraFraming.videoPlain(0x0102030405L, true, au)
        assertEquals(0x03.toByte(), p[0])
        assertArrayEquals(byteArrayOf(0, 0, 0, 1, 2, 3, 4, 5), p.copyOfRange(1, 9))
        assertEquals(1.toByte(), p[9])
        val f = KameraFraming.parse(p) as KameraFrame.Video
        assertEquals(0x0102030405L, f.ptsUs); assertTrue(f.anahtarKare); assertArrayEquals(au, f.au)
        val g = KameraFraming.parse(KameraFraming.videoPlain(7, false, au)) as KameraFrame.Video
        assertFalse(g.anahtarKare)
        val j = KameraFraming.parse(KameraFraming.jsonPlain(KameraFraming.cozunurluk(1920, 1080))) as KameraFrame.Json
        assertEquals("{\"h\":1080,\"t\":\"cozunurluk\",\"w\":1920}", j.text)
    }

    @Test fun anahtarTuretme() {
        val v = fixture("vectors.json")
        val kam = v?.get("kamera") as? Map<*, *>
        if (kam != null) {
            // Mac ile ortak vektor.
            // ikm = aktar.ikm (oturum okm[0..64)).
            val ikmHex = (kam["ikm"] as? String) ?: ((v["aktar"] as Map<*, *>)["ikm"] as String)
            val k = KameraCrypto.deriveKeys(hexToBytes(ikmHex), kam["oturum"] as String)
            assertArrayEquals(hexToBytes(kam["telToMac"] as String), k.telToMac)
            assertArrayEquals(hexToBytes(kam["macToTel"] as String), k.macToTel)
            val plain = KameraFraming.videoPlain((kam["pts_us"] as Number).toLong(), kam["anahtarKare"] as Boolean, hexToBytes(kam["au"] as String))
            assertArrayEquals(hexToBytes(kam["plaintext"] as String), plain)
        }
        // Vektor yoksa: ayni HKDF kalibi, Aktar'dan farkli info ile farkli anahtar.
        val ikm = ByteArray(64) { it.toByte() }
        val k = KameraCrypto.deriveKeys(ikm, "oturum-1")
        assertEquals(32, k.telToMac.size); assertEquals(32, k.macToTel.size)
        assertFalse(k.telToMac.contentEquals(k.macToTel))
        assertFalse(k.telToMac.contentEquals(AktarCrypto.deriveKeys(ikm, "oturum-1").senderToReceiver))
        assertArrayEquals(k.telToMac, KameraCrypto.deriveKeys(ikm, "oturum-1").telToMac)
        // Sifreli tur: tel yazar, mac acar.
        val plain = KameraFraming.videoPlain(1, true, byteArrayOf(9, 8, 7))
        val packet = PeerSealer(k.telToMac).seal(plain)
        assertArrayEquals(plain, PeerOpener(k.telToMac).open(packet))
    }

    @Test fun profilUzaktaSinirli() {
        assertEquals(KameraProfil(720, 30, 4_000_000), KameraProfil.sec(1080, 60, uzak = true))
        assertEquals(KameraProfil(1080, 60, 8_000_000), KameraProfil.sec(1080, 60, uzak = false))
        assertEquals(1920, KameraProfil.sec(1080, 30, false).genislik)
    }

    // --- Kumanda ---

    @Test fun jestEslemesi() {
        assertEquals(KumandaTik("sol"), KumandaEsleme.mesaj(Jest.Dokun(1)))
        assertEquals(KumandaTik("sag"), KumandaEsleme.mesaj(Jest.Dokun(2)))
        assertEquals(KumandaTik("orta"), KumandaEsleme.mesaj(Jest.Dokun(3)))
        assertEquals(KumandaTik("sol", cift = true), KumandaEsleme.mesaj(Jest.CiftDokun))
        assertEquals(KumandaTik("sol", basili = true), KumandaEsleme.mesaj(Jest.SurukleBasla))
        assertEquals(KumandaTik("sol", basili = false), KumandaEsleme.mesaj(Jest.SurukleBitir))
        assertEquals(KumandaKaydir(0.0, 5.0), KumandaEsleme.mesaj(Jest.Kaydir(0f, 5f)))
        val f = KumandaEsleme.mesaj(Jest.Tasi(1f, -1f)) as KumandaFare
        assertTrue(f.dx > 0 && f.dy < 0)
    }

    @Test fun metinFarki() {
        assertEquals(listOf(KumandaKlavye(metin = "a")), KumandaEsleme.metinFarki("", "a"))
        assertEquals(listOf(KumandaKlavye(tus = "sil")), KumandaEsleme.metinFarki("ab", "a"))
        assertEquals(listOf(KumandaKlavye(metin = "x"), KumandaKlavye(tus = "enter")), KumandaEsleme.metinFarki("", "x\n"))
        assertTrue(KumandaEsleme.metinFarki("abc", "abc").isEmpty())
    }

    @Test fun deltaBirlestirmeVeHizSiniri() {
        val b = DeltaBirlestirici(60)
        b.tasi(1f, 1f); b.tasi(2f, 3f)
        val ilk = b.bosalt(1_000)
        assertEquals(1, ilk.size)
        assertTrue(b.bos)
        // 16 ms dolmadan yeni mesaj yok; birikir.
        b.tasi(1f, 0f); b.kaydir(0f, 4f)
        assertTrue(b.bosalt(1_010).isEmpty())
        val ikinci = b.bosalt(1_017)
        assertEquals(2, ikinci.size)
        assertEquals(KumandaKaydir(0.0, 4.0), ikinci[1])
        // 1 sn boyunca her ms olay: en cok 60 mesaj grubu.
        var gruplar = 0
        for (t in 2_000L until 3_000L) { b.tasi(1f, 0f); if (b.bosalt(t).isNotEmpty()) gruplar++ }
        assertTrue("gruplar=$gruplar", gruplar in 55..60)
    }
}
