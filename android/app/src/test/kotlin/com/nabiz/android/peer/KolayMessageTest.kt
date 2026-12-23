package com.nabiz.android.peer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Bolum 18 mesajlari: docs/fixtures/messages.json ornekleri (Mac ile ortak) + oto alani. */
class KolayMessageTest {
    private fun ornekler(): Map<String, Map<*, *>> {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/messages.json")
            if (f.isFile) {
                val items = (PeerJson.parse(f.readText()) as Map<*, *>)["ornekler"] as List<*>
                return items.associate { (it as Map<*, *>)["ad"] as String to it["json"] as Map<*, *> }
            }
            dir = dir.parentFile
        }
        throw AssertionError("messages.json bulunamadi")
    }

    private fun dec(ad: String) = PeerCodec.decode(PeerJson.write(ornekler().getValue(ad)))

    @Test fun panoMetin() {
        val m = dec("pano-metin") as PeerMessage.Pano
        assertEquals("metin", m.tur); assertEquals("Merhaba dünya", m.metin); assertNull(m.resim); assertEquals(1790000200000L, m.ts)
    }

    @Test fun panoResim() {
        val m = dec("pano-resim") as PeerMessage.Pano
        assertEquals("resim", m.tur); assertTrue(m.resim!!.startsWith("iVBOR")); assertNull(m.metin)
    }

    @Test fun linkAc() {
        assertEquals(PeerMessage.LinkAc("https://abdulkadir.dev/yol?x=1#a"), dec("link-ac"))
    }

    @Test fun bulVeDur() {
        assertEquals(PeerMessage.Bul(30), dec("bul"))
        assertEquals(PeerMessage.Bul(null), dec("bul-sure-yok"))
        assertEquals(PeerMessage.BulDur(), dec("bul-dur"))
    }

    @Test fun medyaDurum() {
        val m = dec("medya-durum") as PeerMessage.MedyaDurum
        assertEquals("Spotify", m.uygulama); assertEquals("Şarkı", m.baslik); assertEquals("Sanatçı", m.sanatci)
        assertTrue(m.caliyor); assertEquals(215000L, m.sureMs); assertEquals(42000L, m.konumMs); assertEquals("/9j/4AAQSkZJRg==", m.kapak)
    }

    @Test fun medyaDurumBosYalnizTipYazar() {
        val m = dec("medya-durum-bos") as PeerMessage.MedyaDurum
        assertNull(m.uygulama); assertEquals(false, m.caliyor)
        assertEquals(mapOf<String, Any?>("t" to "medya.durum"), PeerCodec.toMap(m))
    }

    @Test fun medyaKomut() {
        assertEquals(PeerMessage.MedyaKomut("sonraki"), dec("medya-komut"))
        assertEquals(PeerMessage.MedyaKomut("ses+"), dec("medya-komut-ses"))
    }

    @Test fun medyaDurumMac() {
        val m = dec("medya-durum-mac") as PeerMessage.MedyaDurum
        assertNull(m.uygulama); assertTrue(m.caliyor); assertEquals(40, m.ses); assertEquals(false, m.sessiz)
        assertEquals(m, PeerCodec.decode(PeerCodec.encode(m)))
    }

    @Test fun medyaKomutSessiz() {
        assertEquals(PeerMessage.MedyaKomut("sessiz"), dec("medya-komut-sessiz"))
    }

    @Test fun aktarTeklifOto() {
        val m = dec("aktar-teklif-ekran") as PeerMessage.AktarTeklif
        assertEquals("ekran", m.oto)
        assertEquals("ekran", PeerCodec.toMap(m)["oto"])
        val normal = PeerMessage.AktarTeklif("a", emptyList(), 0)
        assertTrue(!PeerCodec.toMap(normal).containsKey("oto"))
    }

    @Test fun gunlugeIcerikBasilmaz() {
        assertEquals("Pano(tur=metin)", PeerMessage.Pano("metin", "gizli parola").toString())
        assertEquals("LinkAc", PeerMessage.LinkAc("https://gizli.example/x").toString())
    }
}
