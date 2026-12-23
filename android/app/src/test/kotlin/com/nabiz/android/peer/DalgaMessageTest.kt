package com.nabiz.android.peer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Bolum 19 mesajlari: docs/fixtures/messages.json ornekleri cozulur ve alanlar dogru okunur. (Tam gidis-donus FixtureTest'te.) */
class DalgaMessageTest {
    private val items: Map<String, Map<*, *>> by lazy {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/messages.json")
            if (f.isFile) {
                val root = PeerJson.parse(f.readText()) as Map<*, *>
                return@lazy (root["ornekler"] as List<*>).associate { (it as Map<*, *>)["ad"] as String to it["json"] as Map<*, *> }
            }
            dir = dir.parentFile
        }
        throw AssertionError("messages.json bulunamadi")
    }

    private fun dec(ad: String) = PeerCodec.decode(PeerJson.write(items[ad] ?: throw AssertionError("ornek yok: $ad")))

    @Test fun dosyaListe() {
        val m = dec("dosya-liste") as DosyaListe
        assertEquals("DCIM/Camera", m.yol); assertEquals(0, m.ofset); assertEquals(200, m.adet); assertEquals(21L, m.id)
        val k = dec("dosya-liste-kok") as DosyaListe
        assertEquals("", k.yol); assertNull(k.ofset)
    }

    @Test fun dosyaSayfa() {
        val m = dec("dosya-sayfa") as DosyaSayfa
        assertTrue(m.son); assertEquals(2, m.ogeler.size)
        assertTrue(m.ogeler[0].klasor); assertNull(m.ogeler[0].boyut)
        assertEquals(3145728L, m.ogeler[1].boyut); assertEquals("image/jpeg", m.ogeler[1].tur)
    }

    @Test fun dosyaIsteVeKucuk() {
        assertEquals(listOf("DCIM/Camera/IMG_0001.jpg", "Download/Belgeler"), (dec("dosya-iste") as DosyaIste).yollar)
        assertNull((dec("dosya-kucuk-istek") as DosyaKucuk).jpeg)
        assertEquals("/9j/4AAQSkZJRg==", (dec("dosya-kucuk-yanit") as DosyaKucuk).jpeg)
    }

    @Test fun aktarOtoVeAtla() {
        assertEquals("istek", (dec("aktar-teklif-istek") as PeerMessage.AktarTeklif).oto)
        val t = dec("aktar-teklif-yedek") as PeerMessage.AktarTeklif
        assertEquals("yedek", t.oto); assertEquals(2, t.dosyalar.size)
        val y = dec("aktar-yanit-atla") as PeerMessage.AktarYanit
        assertEquals(listOf(0), y.atla); assertTrue(y.kabul)
    }

    @Test fun atlaBosIkenYazilmaz() {
        val m = PeerCodec.toMap(PeerMessage.AktarYanit("a", true))
        assertFalse(m.containsKey("atla"))
    }

    @Test fun yedekDurum() {
        val d = dec("yedek-durum") as YedekDurum
        assertEquals(12, d.bekleyen); assertEquals(340, d.toplam); assertEquals(1795000300L, d.son); assertTrue(d.calisiyor)
        val i = dec("yedek-durum-ilk") as YedekDurum
        assertNull(i.son); assertFalse(i.calisiyor)
    }

    @Test fun sms() {
        val k = dec("sms-konusma-sayfa") as SmsKonusmaSayfa
        assertEquals("Ayşe", k.konusmalar[0].kisiAdi); assertNull(k.konusmalar[1].kisiAdi); assertEquals(1, k.konusmalar[0].okunmamis)
        val ms = dec("sms-mesaj-sayfa") as SmsMesajSayfa
        assertFalse(ms.son); assertTrue(ms.mesajlar[0].gelen); assertEquals("gonderildi", ms.mesajlar[1].durum)
        assertEquals(1795000400L, (dec("sms-mesajlar") as SmsMesajlar).once)
        assertEquals("902", (dec("sms-gelen") as SmsGelen).mesaj.mid)
        assertEquals("g-1", (dec("sms-gonder") as SmsGonder).istekId)
        assertEquals("903", (dec("sms-sonuc") as SmsSonuc).mid)
        val b = dec("sms-sonuc-basarisiz") as SmsSonuc
        assertEquals("basarisiz", b.durum); assertNull(b.mid); assertNull(b.id)
    }

    @Test fun icerikLogaSizmaz() {
        assertFalse(dec("sms-gonder").toString().contains("Yoldayım"))
        assertFalse(dec("sms-gelen").toString().contains("Geldin"))
    }
}
