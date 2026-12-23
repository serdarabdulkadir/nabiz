package com.nabiz.android.peer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException

/** Role sanal TCP akisi (bolum 17.4): yuk <-> uzunluk onekli cerceve, kapatma, hiz siniri, sifreli kanal. */
class RelayStreamTest {
    private fun frame(payload: ByteArray) = PeerFraming.encode(payload)

    @Test fun gelenYukUzunlukOnekiyleAkisOlur() {
        val s = RelayVirtualStream({ })
        s.mesajAlindi(byteArrayOf(1, 2, 3))
        s.mesajAlindi(byteArrayOf(9))
        val got = ByteArray(7 + 5)
        var off = 0
        while (off < got.size) off += s.input.read(got, off, got.size - off)
        assertArrayEquals(frame(byteArrayOf(1, 2, 3)) + frame(byteArrayOf(9)), got)
        // Cerceve okuyucu ayni akistan iki yuku ayirir.
        s.mesajAlindi(byteArrayOf(5, 6))
        assertArrayEquals(byteArrayOf(5, 6), AktarFrameReader.read(s.input))
    }

    @Test fun cikanCerceveUzunlukOnekiSoyulur_parcaliYazimda_da() {
        val sent = ArrayList<ByteArray>()
        val s = RelayVirtualStream({ sent += it })
        val f = frame(byteArrayOf(7, 8, 9, 10))
        s.output.write(f, 0, 3)            // yarim cerceve: henuz yok
        assertEquals(0, sent.size)
        s.output.write(f, 3, f.size - 3 + 0)
        assertEquals(1, sent.size)
        assertArrayEquals(byteArrayOf(7, 8, 9, 10), sent[0])
        // Iki cerceve tek yazimda.
        s.output.write(frame(byteArrayOf(1)) + frame(byteArrayOf(2, 3)))
        assertEquals(3, sent.size)
        assertArrayEquals(byteArrayOf(2, 3), sent[2])
    }

    @Test fun gecersizCerceveUzunluguIOHatasi() {
        val s = RelayVirtualStream({ })
        try { s.output.write(byteArrayOf(0, 0, 0, 0)); fail() } catch (_: IOException) { }
    }

    @Test fun kapatmaMesajiEofVerir() {
        val s = RelayVirtualStream({ })
        s.mesajAlindi(byteArrayOf(1))
        s.mesajAlindi(UzakOda.KAPAT)
        s.mesajAlindi(byteArrayOf(2))          // kapaliyken gelen yok sayilir
        assertArrayEquals(byteArrayOf(1), AktarFrameReader.read(s.input))
        assertEquals(null, AktarFrameReader.read(s.input))
        assertEquals(-1, s.input.read())       // EOF kalici
    }

    @Test fun okumaZamanAsimi() {
        val s = RelayVirtualStream({ })
        s.setReadTimeout(30)
        try { s.input.read(); fail() } catch (_: SocketTimeoutException) { }
    }

    @Test fun hizSiniri_sahteSaat() {
        var now = 0L
        val sleeps = ArrayList<Long>()
        val rl = RateLimiter(32L * 1024 * 1024, { now }, { ns -> sleeps += ns; now += ns }, burstNs = 0)
        // 64 MiB anlik gonderim >= 2 sn bekletir (32 MiB/sn).
        repeat(128) { rl.al(512 * 1024) }
        assertEquals(2_000_000_000.0, now.toDouble(), 2_000_000.0)
        assertTrue(sleeps.sum() >= 1_990_000_000L)
    }

    @Test fun sifreliKanalSanalAkisUzerindenCalisir() {
        // Iki uc: A.gonder -> B.mesajAlindi ve tersi (role). Anahtar: gonderen->alici / alici->gonderen.
        lateinit var a: RelayVirtualStream
        lateinit var b: RelayVirtualStream
        a = RelayVirtualStream({ b.mesajAlindi(it) })
        b = RelayVirtualStream({ a.mesajAlindi(it) })
        val k1 = ByteArray(32) { it.toByte() }
        val k2 = ByteArray(32) { (it + 100).toByte() }
        val chA = AktarSecureChannel(a.input, a.output, k1, k2)
        val chB = AktarSecureChannel(b.input, b.output, k2, k1)
        chA.sendControl(AktarControl.Devam(mapOf(1 to 5L)))
        assertEquals(AktarControl.Devam(mapOf(1 to 5L)), chB.receiveControl())
        val data = ByteArray(1000) { (it * 7).toByte() }
        chB.sendData(2, 4096, data, 0, data.size)
        val f = chA.receive() as AktarFrame.Data
        assertEquals(2, f.fid); assertEquals(4096L, f.ofset)
        assertArrayEquals(data, f.buf.copyOfRange(f.off, f.off + f.len))
        // Kapatma: B kapatinca A EOF gorur.
        b.close()
        a.mesajAlindi(UzakOda.KAPAT)
        assertEquals(null, chA.receive())
    }
}
