package com.nabiz.android.bulut

import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerJson
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.PrivateKey

/** Hub uctan uca: sanal misafir (tarayici) ile el sikisma, izin, yukleme, indirme, kopma. Ag yok. */
class BulutOdaHubTest {
    private class MemPartial(val f: AktarFile, val son: MutableMap<String, ByteArray>) : AktarPartial {
        val buf = ByteArrayOutputStream()
        override val length: Long get() = buf.size().toLong()
        override fun openRead(): InputStream = ByteArrayInputStream(buf.toByteArray())
        override fun openAppend(): OutputStream = buf
        override fun reset() { buf.reset() }
        override fun commit(): String { son[f.ad] = buf.toByteArray(); return "mem://" + f.ad }
        override fun discard() { buf.reset() }
    }
    private class MemStorage : AktarStorage {
        val kayitli = HashMap<String, ByteArray>()
        private val p = HashMap<String, MemPartial>()
        override fun freeBytes() = Long.MAX_VALUE / 2
        override fun partial(aid: String, f: AktarFile): AktarPartial = p.getOrPut("$aid/${f.fid}") { MemPartial(f, kayitli) }
    }

    /** Tarayici tarafi (sayfa kriptosunun Kotlin esi). */
    private inner class Misafir(val no: Long) {
        val ozel: PrivateKey; val pub: ByteArray
        var gh: ByteArray? = null; var hg: ByteArray? = null
        var giden = 0L; var gelen = 0L
        val alinanJson = ArrayList<Map<*, *>>()
        val alinanParca = ArrayList<BulutOdaIcerik.Parca>()
        init { val (r, p) = P256.generate(); ozel = P256.privateKeyFromRaw(r); pub = p }

        fun merhaba(k: ByteArray) {
            val j = mapOf("t" to "merhaba", "pub" to BulutOdaLink.b64u(pub), "mac" to BulutOdaLink.b64u(BulutOdaKripto.misafirMac(k, pub)))
            hub.ikili(BulutOdaKripto.be32(no) + PeerJson.write(j).toByteArray())
        }

        fun yolla(o: Map<String, Any?>) = yollaIcerik(BulutOdaIcerik.Json(PeerJson.write(o).toByteArray()))
        fun yollaIcerik(ic: BulutOdaIcerik) {
            giden++
            hub.ikili(BulutOdaKripto.be32(no) + BulutOdaKripto.muhurle(ic.kodla(), gh!!, giden))
        }

        /** Host'tan giden cerceveyi (hedefi bu misafir ise) isler. */
        fun al(cerceve: ByteArray) {
            val (hedef, yuk) = BulutOdaRole.misafirCercevesiCoz(cerceve)!!
            if (hedef != no) return
            if (yuk[0].toInt() == 0x7B) {
                val o = PeerJson.parse(String(yuk)) as Map<*, *>
                val hostPub = BulutOdaLink.b64uCoz(o["pub"] as String)!!
                assertArrayEquals(BulutOdaKripto.hostMac(k, pub, hostPub), BulutOdaLink.b64uCoz(o["mac"] as String))
                val a = BulutOdaKripto.anahtar(ozel, hostPub, k)
                gh = a.gh; hg = a.hg
                return
            }
            val (s, acik) = BulutOdaKripto.ac(yuk, hg!!, gelen)
            gelen = s
            when (val ic = BulutOdaIcerik.coz(acik)) {
                is BulutOdaIcerik.Json -> alinanJson += PeerJson.parse(String(ic.veri)) as Map<*, *>
                is BulutOdaIcerik.Parca -> alinanParca += ic
                null -> {}
            }
        }
        fun json(t: String) = alinanJson.lastOrNull { it["t"] == t }
    }

    private val k = ByteArray(32) { (it + 1).toByte() }
    private val depo = MemStorage()
    private val olaylar = ArrayList<BulutOdaOlay>()
    private val giden = ArrayList<ByteArray>()
    private var kuyruk = 0L
    private var saat = 1_000L
    private val misafirler = HashMap<Long, Misafir>()
    private lateinit var hub: BulutOdaHub

    private fun yeniHub(otomatik: Boolean = false) {
        hub = BulutOdaHub(
            k = k, telefonAdi = "Pixel", ttlMs = 900_000, simdi = { saat }, depo = depo,
            otomatikKabul = { otomatik }, onEvent = { olaylar += it },
            gonder = { f -> giden += f; misafirler.values.forEach { it.al(f) } }, kuyruk = { kuyruk },
        )
    }

    private fun bagla(no: Long): Misafir {
        val m = Misafir(no)
        misafirler[no] = m
        hub.metin("{\"t\":\"katildi\",\"no\":$no}")
        m.merhaba(k)
        assertNotNull(m.gh)
        m.yolla(mapOf("t" to "selam", "ua" to "Mozilla/5.0 (iPhone) Safari/604.1"))
        return m
    }

    @Test fun elSikismaSelamIzinVeBekleyenDurum() {
        yeniHub()
        val m = bagla(1)
        assertEquals("bekliyor", m.json("durum")!!["durum"])
        assertEquals("Pixel", m.json("durum")!!["mac"])
        val yeni = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single()
        assertEquals("iPhone · Safari", yeni.ad)
        hub.izin(yeni.cid, true)
        assertEquals("izinli", m.json("durum")!!["durum"])
        assertNotNull(m.json("gelen"))
        assertEquals(Long.MAX_VALUE, hub.sonKullanma)
    }

    @Test fun yanlisMacliMerhabaYokSayilir() {
        yeniHub()
        val m = Misafir(1); misafirler[1] = m
        hub.metin("{\"t\":\"katildi\",\"no\":1}")
        m.merhaba(ByteArray(32))           // yanlis k
        assertNull(m.gh)
        assertTrue(giden.isEmpty())
    }

    @Test fun yuklemeKabulVeDosyaKaydi() {
        yeniHub()
        val m = bagla(1)
        val cid = (olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single()).cid
        hub.izin(cid, true)
        m.yolla(mapOf("t" to "teklif", "aid" to "A1", "dosyalar" to listOf(mapOf("ad" to "../a.txt", "boyut" to 7L, "tur" to "text/plain"))))
        val teklif = olaylar.filterIsInstance<BulutOdaOlay.Teklif>().single()
        assertEquals("a.txt", teklif.dosyalar[0].ad)
        hub.karar("A1", true)
        val yanit = m.json("yanit")!!
        assertEquals(true, yanit["kabul"])
        val fid = ((yanit["fidler"] as List<*>)[0] as Number).toLong()
        m.yollaIcerik(BulutOdaIcerik.Parca(fid, 0, byteArrayOf(1, 2, 3)))
        m.yollaIcerik(BulutOdaIcerik.Parca(fid, 3, byteArrayOf(4, 5, 6, 7)))
        m.yolla(mapOf("t" to "dosya.son", "fid" to fid))
        assertEquals("tamam", m.json("bitti")!!["sonuc"])
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5, 6, 7), depo.kayitli["a.txt"])
        assertEquals(0, olaylar.filterIsInstance<BulutOdaOlay.TeklifBitti>().single().hatali)
    }

    @Test fun eksikDosyaHataVeOfsetBosluguHata() {
        yeniHub()
        val m = bagla(1)
        hub.izin(olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid, true)
        m.yolla(mapOf("t" to "teklif", "aid" to "A2", "dosyalar" to listOf(mapOf("ad" to "b.bin", "boyut" to 10L))))
        hub.karar("A2", true)
        val fid = ((m.json("yanit")!!["fidler"] as List<*>)[0] as Number).toLong()
        m.yollaIcerik(BulutOdaIcerik.Parca(fid, 0, byteArrayOf(1, 2)))
        m.yolla(mapOf("t" to "dosya.son", "fid" to fid))          // boyut tam degil
        assertEquals("hata", m.json("bitti")!!["sonuc"])
        assertNull(depo.kayitli["b.bin"])
    }

    @Test fun reddedilenTeklifVeBuyukDosya() {
        yeniHub()
        val m = bagla(1)
        hub.izin(olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid, true)
        m.yolla(mapOf("t" to "teklif", "aid" to "A3", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to (1L shl 41)))))
        assertEquals(false, m.json("yanit")!!["kabul"])
        m.yolla(mapOf("t" to "teklif", "aid" to "A4", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        hub.karar("A4", false)
        assertEquals("reddedildi", m.json("yanit")!!["neden"])
    }

    @Test fun izinsizMisafirTeklifGonderemez() {
        yeniHub()
        val m = bagla(1)
        m.yolla(mapOf("t" to "teklif", "aid" to "A5", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertTrue(olaylar.filterIsInstance<BulutOdaOlay.Teklif>().isEmpty())
    }

    @Test fun telefondanMisafireIndirmePencereli() {
        yeniHub()
        val m = bagla(1)
        val cid = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid
        hub.izin(cid, true)
        val boyut = 20L shl 20   // 20 MiB: 16 MiB pencere + sonrasi
        val veri = ByteArray(boyut.toInt()) { (it % 251).toByte() }
        val ids = hub.sun(cid, listOf(BulutOdaDosya("v.bin", "application/octet-stream", boyut, null) { ByteArrayInputStream(veri) }))
        val fid = ids.single()
        val liste = m.json("gelen")!!["dosyalar"] as List<*>
        assertEquals("v.bin", (liste[0] as Map<*, *>)["ad"])
        m.yolla(mapOf("t" to "indir", "fid" to fid))
        // Ilk pencere: en cok 16 MiB, dosya.son henuz yok.
        assertEquals(16L shl 20, m.alinanParca.sumOf { it.bayt.size.toLong() })
        assertNull(m.json("dosya.son"))
        m.yolla(mapOf("t" to "tamam", "fid" to fid, "ofset" to (8L shl 20)))
        assertEquals(20L shl 20, m.alinanParca.sumOf { it.bayt.size.toLong() })
        assertNotNull(m.json("dosya.son"))
        m.yolla(mapOf("t" to "tamam", "fid" to fid, "ofset" to boyut))
        assertTrue(olaylar.any { it is BulutOdaOlay.GonderBitti })
        // Parcalar ardisik ve bayt bayt ayni.
        val topla = ByteArrayOutputStream()
        var beklenen = 0L
        for (p in m.alinanParca) { assertEquals(beklenen, p.ofset); beklenen += p.bayt.size; topla.write(p.bayt) }
        assertArrayEquals(veri, topla.toByteArray())
    }

    @Test fun roleKuyruguDoluykenPompalamaDurur() {
        yeniHub()
        val m = bagla(1)
        val cid = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid
        hub.izin(cid, true)
        val fid = hub.sun(cid, listOf(BulutOdaDosya("v.bin", "x", 2L shl 20, null) { ByteArrayInputStream(ByteArray(2 shl 20)) })).single()
        kuyruk = BulutOdaHub.KUYRUK_ESIK + 1
        m.yolla(mapOf("t" to "indir", "fid" to fid))
        assertEquals(0, m.alinanParca.size)
        kuyruk = 0
        hub.tik()
        assertEquals(2L shl 20, m.alinanParca.sumOf { it.bayt.size.toLong() })
    }

    @Test fun tekrarSayacOlumcul_misafirDusurulur() {
        yeniHub()
        val m = bagla(1)
        val cid = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid
        hub.izin(cid, true)
        // Ayni sayacla ikinci paket: hub misafirin anahtarini siler, sonraki mesajlar yok sayilir.
        val ic = BulutOdaIcerik.Json(PeerJson.write(mapOf("t" to "teklif", "aid" to "Z", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L)))).toByteArray())
        val paket = BulutOdaKripto.be32(1) + BulutOdaKripto.muhurle(ic.kodla(), m.gh!!, m.giden + 1)
        hub.ikili(paket)
        assertEquals(1, olaylar.filterIsInstance<BulutOdaOlay.Teklif>().size)
        hub.ikili(paket)    // tekrar
        assertTrue(olaylar.any { it is BulutOdaOlay.IstemciGitti })
        m.giden += 2
        m.yolla(mapOf("t" to "teklif", "aid" to "Y", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertEquals(1, olaylar.filterIsInstance<BulutOdaOlay.Teklif>().size)
    }

    @Test fun ayrildiAktarimiKesVeKullanmaSuresiBaslar() {
        yeniHub()
        val m = bagla(1)
        val cid = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid
        hub.izin(cid, true)
        m.yolla(mapOf("t" to "teklif", "aid" to "A9", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        saat = 5_000
        hub.metin("{\"t\":\"ayrildi\",\"no\":1}")
        assertTrue(olaylar.any { it is BulutOdaOlay.Iptal && it.id == "A9" })
        assertEquals(5_000L + 900_000, hub.sonKullanma)
        hub.kapat()
        assertTrue(olaylar.last() is BulutOdaOlay.Bitti)
    }

    @Test fun otomatikKabul() {
        yeniHub(otomatik = true)
        val m = bagla(1)
        hub.izin(olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid, true)
        m.yolla(mapOf("t" to "teklif", "aid" to "AO", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertEquals(true, m.json("yanit")!!["kabul"])
        assertFalse(giden.isEmpty())
    }

    @Test fun unutSonrasiIzinYenidenSorulur() {
        yeniHub()
        val m = bagla(1)
        val cid = olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().single().cid
        hub.izin(cid, true)
        assertEquals(BulutOdaIzin.IZINLI, hub.durum(cid))
        m.yolla(mapOf("t" to "teklif", "aid" to "U1", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertTrue(hub.unut(cid))
        // Kayit silindi, aktarim kesildi, bagli tarayiciya reddedildi bildirildi.
        assertNull(hub.durum(cid))
        assertTrue(olaylar.any { it is BulutOdaOlay.Iptal && it.id == "U1" })
        assertEquals("reddedildi", m.json("durum")!!["durum"])
        assertFalse(hub.unut(cid))
        // Unutulan oturum yeni el sikismaya dek yok sayilir: teklif gecmez.
        val onceki = olaylar.filterIsInstance<BulutOdaOlay.Teklif>().size
        m.yolla(mapOf("t" to "teklif", "aid" to "U2", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertEquals(onceki, olaylar.filterIsInstance<BulutOdaOlay.Teklif>().size)
        // Ayni tarayici (ayni anahtar) tekrar gelirse izin yeniden istenir (bekliyor), izinsiz teklif gecmez.
        m.giden = 0; m.gelen = 0
        m.merhaba(k)
        m.yolla(mapOf("t" to "selam", "ua" to "Mozilla/5.0 (iPhone) Safari/604.1"))
        assertEquals(2, olaylar.filterIsInstance<BulutOdaOlay.IstemciYeni>().size)
        assertEquals(BulutOdaIzin.BEKLIYOR, hub.durum(cid))
        assertEquals("bekliyor", m.json("durum")!!["durum"])
        m.yolla(mapOf("t" to "teklif", "aid" to "U3", "dosyalar" to listOf(mapOf("ad" to "x", "boyut" to 1L))))
        assertEquals(onceki, olaylar.filterIsInstance<BulutOdaOlay.Teklif>().size)
    }
}
