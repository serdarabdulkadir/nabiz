package com.nabiz.desktop

import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.EsListesi
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerMessage
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.Base64

/** pin.properties -> esler.json tasimasi (plan bolum 2), unutma ve Aktar'in ese bagliligi. Yalniz gecici klasor. */
class EsTasimaTest {
    private val dir: File = Files.createTempDirectory("nabiz-es").toFile()
    private val pinFile = File(dir, "pin.properties")
    private val listeFile = File(dir, "esler.json")
    private val yedekFile = File(dir, "esler.yedek.json")

    @After fun sil() { dir.deleteRecursively() }

    private fun anahtar() = P256.generate().second

    /** Eski surumun yazdigi bicim. */
    private fun eskiPin(pub: ByteArray, ad: String) =
        pinFile.writeText("#Mon Dec 01 10:00:00 TRT 2026\nad=$ad\npub=${Base64.getEncoder().encodeToString(pub).replace("=", "\\=")}\n")

    private fun liste() = EsListesi.coz(listeFile.readText())!!

    @Test fun eskiPindenTasinir() {
        val pub = anahtar()
        eskiPin(pub, "Tel")
        File(dir, "ayarlar.properties").writeText("ortakPano=false\n")
        val k = Kimlik(dir)
        assertEquals("Tel", k.pin()?.ad)
        assertTrue(k.pin()!!.pub.contentEquals(pub))
        val es = liste().esler.single()
        assertFalse(es.izinli("pano"))
        assertTrue(es.izinli("link"))
        assertNull(es.cihazId)
        assertEquals(listeFile.readText(), yedekFile.readText())
        assertTrue(pinFile.isFile)
        // POSIX izni yalniz Mac / Linux dosya sisteminde var; Windows'ta dosya %APPDATA% altinda kullanici profilinin izinlerini alir.
        if ("posix" in dir.toPath().fileSystem.supportedFileAttributeViews()) for (f in listOf(pinFile, listeFile, yedekFile)) {
            assertEquals("rw-------", PosixFilePermissions.toString(Files.getPosixFilePermissions(f.toPath())))
        }
    }

    @Test fun cihazIdIlkHelloIleSabitlenir() {
        val k = Kimlik(dir)
        val es = k.eslestir(anahtar(), "Tel")!!
        k.cihazIdSabitle(es, "ilk")
        k.cihazIdSabitle(es, "sonraki")
        assertEquals("ilk", Kimlik(dir).es(es)?.cihazId)
    }

    @Test fun unutulanEsDirilmez() {
        val k = Kimlik(dir)
        val es = k.eslestir(anahtar(), "Tel")!!
        k.unut(es)
        k.cihazIdSabitle(es, "gec-gelen")
        assertFalse(pinFile.exists() || listeFile.exists() || yedekFile.exists())
        assertNull(Kimlik(dir).pin())
    }

    @Test fun eskiSurumdeSilinenEsDirilmez() {
        Kimlik(dir).eslestir(anahtar(), "Tel")
        pinFile.delete()
        assertNull(Kimlik(dir).pin())
        assertNull(Kimlik(dir).pin())
        assertFalse(listeFile.exists() || yedekFile.exists())
    }

    @Test fun telefonDegisimiEskisininYeriniAlir() {
        val k = Kimlik(dir)
        k.eslestir(anahtar(), "A")
        val b = anahtar()
        k.eslestir(b, "B")
        assertEquals(1, liste().esler.size)
        assertTrue(Kimlik(dir).pin()!!.pub.contentEquals(b))
        assertEquals(1, k.kabulKumesi().size)
    }

    @Test fun bozukListeYedektenGelirVeSaklanir() {
        Kimlik(dir).eslestir(anahtar(), "Tel")
        listeFile.writeText("{bozuk")
        assertEquals("Tel", Kimlik(dir).pin()?.ad)
        assertEquals("{bozuk", File(dir, "esler.json.bozuk").readText())
        assertEquals("Tel", liste().esler.single().ad)
    }

    @Test fun okunamayanAynaEsiSilmez() {
        Kimlik(dir).eslestir(anahtar(), "Tel")
        pinFile.writeText("pub=!!!")
        assertEquals("Tel", Kimlik(dir).pin()?.ad)
        assertTrue(File(dir, "pin.properties.bozuk").isFile)
    }

    @Test fun silinemeyenKayitBosaltilirVeDirilmez() {
        val k = Kimlik(dir, dosyaSil = { false })
        k.unut(k.eslestir(anahtar(), "Tel")!!)
        assertTrue(listOf(pinFile, listeFile, yedekFile).all { it.isFile && it.length() == 0L })
        val yeni = Kimlik(dir)
        assertNull(yeni.pin())
        assertFalse(yeni.depoBozuk)
    }

    @Test fun silinemeyenVeBosaltilamayanKayitHataVerir() {
        val k = Kimlik(dir, dosyaSil = { if (it.name == "pin.properties") { it.setWritable(false); false } else it.delete() })
        val es = k.eslestir(anahtar(), "Tel")!!
        assertThrows(java.io.IOException::class.java) { k.unut(es) }
        assertFalse(listeFile.exists() || yedekFile.exists())
    }

    @Test fun listeYokkenBozukPinBildirilir() {
        pinFile.writeText("pub=!!!")
        val k = Kimlik(dir)
        assertNull(k.pin())
        assertTrue(k.depoBozuk)
    }

    @Test fun baskaEstenAyniAidYokSayilir() {
        val kimlik = Kimlik(dir)
        val sunucu = Sunucu(kimlik, Olcum(), onMessage = { _, _ -> })
        val aktar = Aktar(sunucu, Ayarlar(dir), File(dir, "gelen"))
        val a = EsId.of(anahtar())
        val b = EsId.of(anahtar())
        val teklif = PeerMessage.AktarTeklif("aid-1", listOf(AktarFile(0, "a.txt", 3, "text/plain", null)), 3)
        aktar.handle(a, teklif)
        aktar.handle(b, teklif.copy(dosyalar = listOf(AktarFile(0, "b.txt", 3, "text/plain", null))))
        aktar.handle(b, PeerMessage.AktarIptal("aid-1"))
        aktar.handle(b, PeerMessage.AktarYanit("aid-1", false, "reddedildi"))
        aktar.handle(b, PeerMessage.AktarBitti("aid-1", "tamam"))
        assertEquals("a.txt", aktar.satirlar.value.single().baslik)
        assertEquals(AktarDurum.ONAY_BEKLIYOR, aktar.satirlar.value.single().durum)
        assertEquals(1, aktar.bekleyen.value.size)
        aktar.handle(a, PeerMessage.AktarIptal("aid-1"))
        assertEquals(AktarDurum.IPTAL, aktar.satirlar.value.single().durum)
    }
}
