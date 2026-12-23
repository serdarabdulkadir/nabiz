package com.nabiz.android.peer

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** Plan bolum 2: es listesi kurallari (Swift tarafiyla ayni senaryolar). */
class EsListesiTest {
    private val a = P256.generate().second
    private val b = P256.generate().second
    private val c = P256.generate().second
    private val genel = mapOf("pano" to true, "bildirim" to true, "durum" to true)

    @After fun sinirGeriAl() { EsListesi.enFazla = 1 }

    private fun yukle(l: String?, y: String?, p: EskiPin?) = EsYukleyici.yukle(l, y, p, genel, 100L)
    private fun tek(k: ByteArray, ad: String = "T", cihazId: String? = null) =
        EsListesi().ekle(EsKaydi(k, ad, cihazId = cihazId, izinler = genel))!!

    // Kural 1
    @Test fun eskiPindenTekKayitliListe() {
        val s = yukle(null, null, EskiPin(a, "Pixel", "id-1"))
        val l = s.liste!!
        assertEquals(EsKaynak.ESKI_PIN, s.kaynak)
        assertTrue(s.yazilmali)
        assertEquals(1, l.esler.size)
        assertArrayEquals(a, l.birincil); assertArrayEquals(a, l.aynaAnahtar)
        assertEquals(genel, l.esler[0].izinler)          // bugunku genel ayarlar kopyalanir
        assertEquals("id-1", l.esler[0].cihazId)
    }

    @Test fun hicbirSeyYoksaEsYok() {
        val s = yukle(null, null, null)
        assertNull(s.liste); assertFalse(s.bozukVeEsYok); assertFalse(s.yazilmali)
    }

    // Kural 2
    @Test fun bozukListeYedegeDuser() {
        val l = tek(a)
        val s = yukle("{bozuk", l.metin(), EskiPin(a, "T"))
        assertEquals(EsKaynak.YEDEK, s.kaynak)
        assertEquals(listOf(EsKaynak.LISTE), s.bozuk)
        assertTrue(s.yazilmali)
        assertArrayEquals(a, s.liste!!.birincil)
    }

    @Test fun ikisiBozuksaEskiPineDuser() {
        val s = yukle("x", "y", EskiPin(a, "T"))
        assertEquals(EsKaynak.ESKI_PIN, s.kaynak)
        assertEquals(listOf(EsKaynak.LISTE, EsKaynak.YEDEK), s.bozuk)
        assertNotNull(s.liste)
    }

    @Test fun ikisiBozukVePinYoksaSessizEsYokDenmez() {
        val s = yukle("x", "y", null)
        assertNull(s.liste); assertTrue(s.bozukVeEsYok)
    }

    @Test fun nesliBuyukOlanKazanir() {
        val eski = tek(a)
        val yeni = eski.ekle(EsKaydi(b, "B", izinler = genel), enFazla = 8)!!
        assertTrue(yeni.nesil > eski.nesil)
        val s1 = yukle(yeni.metin(), eski.metin(), EskiPin(a, "T"))
        assertEquals(2, s1.liste!!.esler.size); assertEquals(EsKaynak.LISTE, s1.kaynak); assertTrue(s1.yazilmali)  // kopyalar farkli: iyilestir
        val s2 = yukle(eski.metin(), yeni.metin(), EskiPin(a, "T"))
        assertEquals(2, s2.liste!!.esler.size); assertEquals(EsKaynak.YEDEK, s2.kaynak)
    }

    @Test fun saglamListeDegismezVeYazilmaz() {
        val l = tek(a)
        val s = yukle(l.metin(), l.metin(), EskiPin(a, "T"))
        assertFalse(s.yazilmali)
        assertEquals(l.metin(), s.liste!!.metin())
    }

    @Test fun jsonGidisDonus() {
        EsListesi.enFazla = 8
        val l = tek(a, "A", "ID-A").ekle(EsKaydi(b, "B", "id-b", "m", "windows", listOf("durum", "pano"), 5L, 6L, true, mapOf("aktar" to true), "h", 9, "x.y:1"))!!
        val r = EsListesi.coz(l.metin())!!
        assertEquals(l.metin(), r.metin())
        assertEquals(2, r.esler.size)
        assertEquals(listOf("durum", "pano"), r.esler[1].ozellikler)
        assertTrue(r.esler[1].uzakAcik)
        assertNull(EsListesi.coz("""{"surum":2,"nesil":1,"esler":[]}"""))
    }

    // Kural 3
    @Test fun eskiSurumdeEklenenPinListeyeEklenir() {
        EsListesi.enFazla = 8
        val l = tek(a)
        // eski surumde a silinip b eslendi: ayna a'ydi, eski pin simdi b
        val s = yukle(l.metin(), l.metin(), EskiPin(b, "B"))
        assertEquals(1, s.liste!!.esler.size)
        assertArrayEquals(b, s.liste!!.birincil)
        assertEquals(EsListesi.YENI_ES_IZINLERI, s.liste!!.esler[0].izinler)   // yeni es: yalniz durum + aktar
        assertTrue(s.yazilmali)
    }

    @Test fun eskiSurumdeSilinenEsListedenDuser() {
        val l = tek(a)
        val s = yukle(l.metin(), l.metin(), null)         // ayna var, eski pin yok
        assertNull(s.liste); assertTrue(s.yazilmali)
    }

    @Test fun eskiSurumdeSilinenIkiEstenBiriKalir() {
        val l = tek(a).ekle(EsKaydi(b, "B", izinler = genel), enFazla = 8)!!   // birincil a, ayna a
        val s = yukle(l.metin(), l.metin(), null)
        assertEquals(1, s.liste!!.esler.size)
        assertArrayEquals(b, s.liste!!.birincil); assertArrayEquals(b, s.liste!!.aynaAnahtar)
    }

    // Kural 4
    @Test fun unutHerKopyadanSilerVeDirilmez() {
        val l = tek(a).ekle(EsKaydi(b, "B", izinler = genel), enFazla = 8)!!
        val u = l.unut(a)
        assertArrayEquals(b, u.birincil); assertArrayEquals(b, u.aynaAnahtar)
        val plan = u.yazimPlani()
        assertEquals(plan.listeMetni, plan.yedekMetni)               // yedek eski es ile kalmaz
        assertArrayEquals(b, plan.eskiPin!!.anahtar)
        // bozuk liste + yedek + ayna ile acilis: a geri gelmez
        val s = yukle("x", plan.yedekMetni, plan.eskiPin)
        assertNull(s.liste!!.bul(a))
        // son es de unutulunca her sey silinir
        val son = u.unut(b).yazimPlani()
        assertNull(son.listeMetni); assertNull(son.yedekMetni); assertNull(son.eskiPin)
        assertNull(yukle(null, null, son.eskiPin).liste)
    }

    @Test fun bilinmeyenAnahtarUnutDegistirmez() { val l = tek(a); assertSame(l, l.unut(b)) }

    // Kural 5
    @Test fun cihazIdIlkHellodaSabitlenir() {
        val l = tek(a)
        val s = l.cihazIdSabitle(a, "ID-1")
        assertEquals("ID-1", s.bul(a)!!.cihazId)
        assertSame(s, s.cihazIdSabitle(a, "baska"))                   // sonradan degisirse yok sayilir
        EsListesi.enFazla = 8
        val iki = s.ekle(EsKaydi(b, "B", izinler = genel), 8)!!
        assertSame(iki, iki.cihazIdSabitle(b, "id-1"))                // baska esin id'si (buyuk/kucuk harf fark etmez)
        assertNull(iki.bul(b)!!.cihazId)
    }

    @Test fun ayniCihazIdYeniAnahtarEskiyiOtomatikSilmez() {
        EsListesi.enFazla = 8
        val l = tek(a, cihazId = "ID-1")
        val oneri = l.eskiKayitOnerisi(b, "id-1")
        assertArrayEquals(a, oneri!!.anahtar)
        val iki = l.ekle(EsKaydi(b, "B", cihazId = "id-1"), 8)!!
        assertEquals(2, iki.esler.size)                               // eski kayit silinmedi
        assertNull(l.eskiKayitOnerisi(a, "id-1"))
    }

    // Sinir ve coklu slot
    @Test fun asamaAdaYeniEsEskisininYerineGecer() {
        assertEquals(1, EsListesi.enFazla)
        val l = tek(a).ekle(EsKaydi(b, "B"))!!
        assertEquals(1, l.esler.size); assertArrayEquals(b, l.birincil)
        assertEquals(EsListesi.YENI_ES_IZINLERI, l.esler[0].izinler)
    }

    @Test fun cokluSlotSekizeKadar() {
        EsListesi.enFazla = 8
        var l = EsListesi()
        val anahtarlar = (1..8).map { P256.generate().second }
        anahtarlar.forEach { l = l.ekle(EsKaydi(it, "E"))!! }
        assertEquals(8, l.esler.size)
        assertArrayEquals(anahtarlar[0], l.birincil)                  // birincil ilk es
        assertNull(l.ekle(EsKaydi(P256.generate().second, "9"), EsListesi.enFazla))  // dokuzuncu reddedilir
        assertEquals(8, EsListesi.coz(l.metin())!!.esler.size)
        EsListesi.enFazla = 99; assertEquals(8, EsListesi.enFazla)
        EsListesi.enFazla = 0; assertEquals(1, EsListesi.enFazla)
    }

    @Test fun ayniAnahtarYenidenEklenirseIzinKorunur() {
        EsListesi.enFazla = 8
        val l = tek(a).izinAyarla(a, "sms", true)
        val r = l.ekle(EsKaydi(a, "Yeni ad", izinler = EsListesi.YENI_ES_IZINLERI), 8)!!
        assertEquals(1, r.esler.size); assertEquals("Yeni ad", r.esler[0].ad)
        assertTrue(r.esler[0].izinli("sms"))
    }

    @Test fun birincilUnutulunca() {
        EsListesi.enFazla = 8
        val l = tek(a).ekle(EsKaydi(b, "B"), 8)!!.ekle(EsKaydi(c, "C"), 8)!!
        assertArrayEquals(b, l.unut(a).birincil)
        assertArrayEquals(a, l.unut(b).birincil)
        assertArrayEquals(c, l.birincilYap(c).birincil)
        assertSame(l, l.birincilYap(P256.generate().second))
    }

    // Pano halkasi
    @Test fun panoHalkasiYankiyiEngeller() {
        val h = PanoHalkasi()
        h.yazildi("merhaba\r\ndunya", 0)
        h.yazildi("ikinci", 1_000)
        // iki esten art arda yazim: ilkinin gec gelen degisim olayi da yayilmaz
        assertFalse(h.yayilmali("merhaba\ndunya", 2_000))
        assertFalse(h.yayilmali("ikinci", 2_000))
        assertTrue(h.yayilmali("kullanici kopyasi", 2_000))
        assertFalse(h.yayilmali("ikinci", 2_000))                     // tuketilmez
        assertFalse(h.yayilmali("ikinci", 60_999))                    // sinirda hala gecerli
        assertTrue(h.yayilmali("merhaba\ndunya", 61_001))             // 60 sn sonra
    }

    @Test fun panoHalkasiOnAltiKayitTutar() {
        val h = PanoHalkasi()
        (1..17).forEach { h.yazildi("m$it", it.toLong()) }
        assertTrue(h.yayilmali("m1", 20))                             // en eski dustu
        assertFalse(h.yayilmali("m2", 20)); assertFalse(h.yayilmali("m17", 20))
    }

    @Test fun ayniAnahtarYenidenEklenirseCihazIdVeUzakAcikKorunur() {
        EsListesi.enFazla = 8
        val l = EsListesi().ekle(EsKaydi(a, "A", cihazId = "ID-1", uzakAcik = true))!!
        val r = l.ekle(EsKaydi(a, "A2", cihazId = null, uzakAcik = false), 8)!!
        assertEquals("ID-1", r.esler[0].cihazId); assertTrue(r.esler[0].uzakAcik)
    }

    @Test fun enFazla1DonusundeCokKayitSilinmezYeniEsEklenmez() {
        EsListesi.enFazla = 8
        val l = tek(a).ekle(EsKaydi(b, "B"), 8)!!
        EsListesi.enFazla = 1
        assertNull(l.ekle(EsKaydi(c, "C")))
        assertEquals(2, l.esler.size)
        assertEquals(2, l.ekle(EsKaydi(b, "B2"))!!.esler.size)        // mevcut anahtar yine guncellenir
    }

    @Test fun yazimSirasiEskiPinListeYedek() {
        assertEquals(listOf(YazimPlani.Adim.ESKI_PIN, YazimPlani.Adim.LISTE, YazimPlani.Adim.YEDEK), YazimPlani.SIRA)
    }

    @Test fun unutYazimiPinSonrasiListedenOnceCokerseEsDirilmez() {
        EsListesi.enFazla = 8
        val once = tek(a).ekle(EsKaydi(b, "B", izinler = genel), 8)!!
        val sonra = once.unut(a)
        // adim 1 (eski pin = b) yazildi, adim 2 (liste) cokmeden once kesildi: disk hala `once` + yeni pin
        val s = yukle(once.metin(), once.metin(), sonra.yazimPlani().eskiPin)
        assertNull(s.liste!!.bul(a)); assertArrayEquals(b, s.liste!!.birincil)
        // son es unutuldu, pin silindi ama liste kaldi
        val s2 = yukle(sonra.metin(), sonra.metin(), null)
        assertNull(s2.liste)
    }

    @Test fun eskiPinBirincilOlmayanEsiGosterirseOBirincilOlur() {
        EsListesi.enFazla = 8
        val l = tek(a).ekle(EsKaydi(b, "B"), 8)!!
        val s = yukle(l.metin(), l.metin(), EskiPin(b, "B"))
        assertArrayEquals(b, s.liste!!.birincil); assertTrue(s.yazilmali)
        assertNull(s.liste!!.bul(a))                                  // eski ayna yerinden edildi
    }

    @Test fun mevcutCihazIdYenidenEklemeyleDegismezBosuDolar() {
        EsListesi.enFazla = 8
        val l = EsListesi().ekle(EsKaydi(a, "A", cihazId = "ID-1"))!!
        assertEquals("ID-1", l.ekle(EsKaydi(a, "A", cihazId = "ID-2"), 8)!!.esler[0].cihazId)
        val bos = EsListesi().ekle(EsKaydi(a, "A"))!!
        assertEquals("ID-3", bos.ekle(EsKaydi(a, "A", cihazId = "ID-3"), 8)!!.esler[0].cihazId)
    }

    @Test fun ayniNesildeFarkliKopyalardaListeKazanirYedekEsitlenir() {
        val l1 = tek(a)
        val l2 = l1.copy(esler = l1.esler.map { it.copy(ad = "Yedekteki") })   // ayni nesil, farkli icerik
        val s = yukle(l1.metin(), l2.metin(), EskiPin(a, "T"))
        assertEquals(EsKaynak.LISTE, s.kaynak)
        assertEquals("T", s.liste!!.esler[0].ad)
        assertTrue(s.yazilmali)
    }
}
