package com.nabiz.android.kolay

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KolayKurallarTest {
    @Test fun urlGecerliSemalar() {
        assertTrue(UrlKurallari.gecerli("https://abdulkadir.dev/yol?x=1#a"))
        assertTrue(UrlKurallari.gecerli("HTTP://ornek.com"))
        assertFalse(UrlKurallari.gecerli("ftp://ornek.com"))
        assertFalse(UrlKurallari.gecerli("javascript:alert(1)"))
        assertFalse(UrlKurallari.gecerli("file:///etc/passwd"))
        assertFalse(UrlKurallari.gecerli("https://"))
        assertFalse(UrlKurallari.gecerli("https:///yol"))
        assertFalse(UrlKurallari.gecerli("https://a.com/ b"))
        assertFalse(UrlKurallari.gecerli(""))
    }

    @Test fun urlUzunlukSiniri() {
        val taban = "https://a.com/"
        assertTrue(UrlKurallari.gecerli(taban + "x".repeat(4096 - taban.length)))
        assertFalse(UrlKurallari.gecerli(taban + "x".repeat(4097 - taban.length)))
    }

    @Test fun metindenUrlAyiklar() {
        assertEquals("https://abdulkadir.dev/a", UrlKurallari.ayikla("Bak şuna: https://abdulkadir.dev/a güzel"))
        assertEquals("https://x.com/a", UrlKurallari.ayikla("Bkz (https://x.com/a)."))
        assertEquals("http://x.com", UrlKurallari.ayikla("http://x.com\nİkinci satır"))
        assertEquals("https://a.com", UrlKurallari.ayikla("https://a.com https://b.com"))
        assertNull(UrlKurallari.ayikla("link yok, ftp://x.com"))
        assertNull(UrlKurallari.ayikla(""))
    }

    @Test fun hassasPanoGonderilmez() {
        assertEquals(PanoKurallari.Karar.HASSAS, PanoKurallari.metinKarar(true, true, "parola", null))
        assertEquals(PanoKurallari.Karar.HASSAS, PanoKurallari.resimKarar(true, true, 100))
        assertEquals(PanoKurallari.Karar.GONDER, PanoKurallari.metinKarar(true, false, "merhaba", null))
    }

    @Test fun panoKapaliBosBuyukAyni() {
        assertEquals(PanoKurallari.Karar.KAPALI, PanoKurallari.metinKarar(false, false, "x", null))
        assertEquals(PanoKurallari.Karar.BOS, PanoKurallari.metinKarar(true, false, "", null))
        assertEquals(PanoKurallari.Karar.BOS, PanoKurallari.metinKarar(true, false, null, null))
        assertEquals(PanoKurallari.Karar.GONDER, PanoKurallari.metinKarar(true, false, "a".repeat(PanoKurallari.MAX_METIN_BAYT), null))
        assertEquals(PanoKurallari.Karar.BUYUK, PanoKurallari.metinKarar(true, false, "a".repeat(PanoKurallari.MAX_METIN_BAYT + 1), null))
        val oz = PanoKurallari.ozet("selam".toByteArray())
        assertEquals(PanoKurallari.Karar.AYNI, PanoKurallari.metinKarar(true, false, "selam", oz))
        assertEquals(PanoKurallari.Karar.GONDER, PanoKurallari.metinKarar(true, false, "baska", oz))
    }

    @Test fun resimBoyutSiniri() {
        assertEquals(PanoKurallari.Karar.GONDER, PanoKurallari.resimKarar(true, false, 700 * 1024))
        assertEquals(PanoKurallari.Karar.BUYUK, PanoKurallari.resimKarar(true, false, 700 * 1024 + 1))
        assertEquals(PanoKurallari.Karar.BOS, PanoKurallari.resimKarar(true, false, 0))
    }

    @Test fun ozetBilinenDeger() {
        assertEquals("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", PanoKurallari.ozet("hello".toByteArray()))
    }

    @Test fun ekranGoruntusuYolu() {
        assertTrue(EkranYolu.ekranGoruntusu("Pictures/Screenshots/"))
        assertTrue(EkranYolu.ekranGoruntusu("DCIM/Screenshots/"))
        assertTrue(EkranYolu.ekranGoruntusu("Pictures/screenshots"))
        assertTrue(EkranYolu.ekranGoruntusu(null, "/storage/emulated/0/Pictures/Screenshots/a.png"))
        assertFalse(EkranYolu.ekranGoruntusu("DCIM/Camera/"))
        assertFalse(EkranYolu.ekranGoruntusu("Pictures/MyScreenshotsBackup/"))
        assertFalse(EkranYolu.ekranGoruntusu(null, null))
    }

    @Test fun medyaKomutEsleme() {
        assertEquals(MedyaIslem.OYNAT, MedyaKomutlari.esle("oynat", true))
        assertEquals(MedyaIslem.DURAKLAT, MedyaKomutlari.esle("duraklat", false))
        assertEquals(MedyaIslem.DURAKLAT, MedyaKomutlari.esle("degistir", true))
        assertEquals(MedyaIslem.OYNAT, MedyaKomutlari.esle("degistir", false))
        assertEquals(MedyaIslem.SONRAKI, MedyaKomutlari.esle("sonraki", false))
        assertEquals(MedyaIslem.ONCEKI, MedyaKomutlari.esle("onceki", false))
        assertEquals(MedyaIslem.SES_ARTIR, MedyaKomutlari.esle("ses+", false))
        assertEquals(MedyaIslem.SES_AZALT, MedyaKomutlari.esle("ses-", false))
        assertNull(MedyaKomutlari.esle("bilinmeyen", false))
        assertEquals(MedyaIslem.SESSIZ, MedyaKomutlari.esle("sessiz", true))
        assertTrue(MedyaKomutlari.MAC_EYLEMLERI.all { MedyaKomutlari.esle(it, false) != null })
    }

    @Test fun bulSureSiniri() {
        assertEquals(30, BulKurallari.sure(null))
        assertEquals(30, BulKurallari.sure(0))
        assertEquals(30, BulKurallari.sure(-5))
        assertEquals(45, BulKurallari.sure(45))
        assertEquals(120, BulKurallari.sure(120))
        assertEquals(120, BulKurallari.sure(9999))
    }

    private fun hedef(k: KarsiMedya?, simdi: Long, buCaliyor: Boolean = false, ayar: Boolean = true, bagli: Boolean = true) =
        AkilliMedya.karar(ayar, bagli, buCaliyor, k, simdi)

    @Test fun akilliMedyaKararTablosu() {
        val calan = AkilliMedya.haber(null, true, 1_000)
        // kural 1: yerel caliyorsa (ikisi de calsa da) yerel
        assertEquals(MedyaHedef.YEREL, hedef(calan, 2_000, buCaliyor = true))
        // kural 2
        assertEquals(MedyaHedef.KARSI, hedef(calan, 2_000))
        // kural 4
        assertEquals(MedyaHedef.YEREL, hedef(null, 2_000))
        assertEquals(MedyaHedef.YEREL, hedef(calan, 2_000, ayar = false))
        assertEquals(MedyaHedef.YEREL, hedef(calan, 2_000, bagli = false))
        // hic calmamis karsi: hak yok
        assertEquals(MedyaHedef.YEREL, hedef(AkilliMedya.haber(null, false, 1_000), 2_000))
    }

    @Test fun akilliMedyaBayatlik() {
        val calan = AkilliMedya.haber(null, true, 1_000)
        assertEquals(MedyaHedef.KARSI, hedef(calan, 16_000))
        assertEquals(MedyaHedef.YEREL, hedef(calan, 16_001))
        // bayat "caliyor"dan sonra gelen "durdu", hakki yenilemez
        assertEquals(1_000L, AkilliMedya.haber(calan, false, 90_000).sonCaldiMs)
    }

    @Test fun akilliMedyaAltmisSaniyeHakki() {
        val durdu = AkilliMedya.haber(AkilliMedya.haber(null, true, 1_000), false, 10_000)
        assertEquals(MedyaHedef.KARSI_TUSLAR, hedef(durdu, 70_000))
        assertEquals(MedyaHedef.YEREL, hedef(durdu, 70_001))
        // yinelenen "duraklatildi" sureyi uzatmaz
        assertEquals(10_000L, AkilliMedya.haber(durdu, false, 40_000).sonCaldiMs)
        // yerelde calma baslarsa hak duser, yerel durunca geri gelmez
        val dustu = AkilliMedya.yerel(durdu, true)
        assertEquals(MedyaHedef.YEREL, hedef(dustu, 20_000))
        // karsi hala caliyorsa yerel durunca yine karsi
        val ikisi = AkilliMedya.yerel(AkilliMedya.haber(null, true, 1_000), true)
        assertEquals(MedyaHedef.KARSI, hedef(ikisi, 2_000))
    }

    @Test fun akilliMedyaSesYonu() {
        assertEquals("ses+", AkilliMedya.sesEylemi(1, false))
        assertEquals("ses-", AkilliMedya.sesEylemi(-1, false))
        assertNull(AkilliMedya.sesEylemi(0, false))
        assertEquals("sessiz", AkilliMedya.sesEylemi(101, true))
        assertEquals("sessiz", AkilliMedya.sesEylemi(-100, false))
        assertNull(AkilliMedya.sesEylemi(-100, true))
        assertEquals("sessiz", AkilliMedya.sesEylemi(100, true))
        assertNull(AkilliMedya.sesEylemi(100, false))
    }
}
