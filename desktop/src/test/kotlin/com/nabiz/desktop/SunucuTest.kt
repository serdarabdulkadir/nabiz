package com.nabiz.desktop

import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerEvent
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.PeerRole
import com.nabiz.android.peer.PeerSession
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.Socket
import java.nio.file.Files

/** Yerel dongude telefon gibi baglanir: el sikisma, SAS onayi (iki taraf), hello/sub/stats, pin kaydi. */
class SunucuTest {
    /** Telefon tarafi: verilen kimlikle baglanir, Ready olana kadar surer. Pinliyse v1, degilse kod onayi. */
    private class Tel(val sunucu: Sunucu, priv: ByteArray, val pub: ByteArray, pinli: ByteArray?) {
        val oturum = PeerSession(
            PeerRole.TELEFON, P256.privateKeyFromRaw(priv), pub, "Tel", pinli, ByteArray(16) { 7 },
            PeerMessage.Hello("Tel", "1", 1, "tel-id", "android"),
        )
        val sock = Socket("127.0.0.1", sunucu.state.value.port).apply { soTimeout = 100 }
        var kapandi = false
        private fun yaz(ev: List<PeerEvent>) {
            ev.filterIsInstance<PeerEvent.Send>().forEach { sock.getOutputStream().write(it.bytes) }
        }

        /** `bitti` olana, karsi taraf kapatana ya da sure dolana kadar okur. */
        fun sur(bitti: () -> Boolean) {
            val buf = ByteArray(65536)
            val end = System.currentTimeMillis() + 8000
            while (!bitti() && !kapandi && System.currentTimeMillis() < end) {
                val n = try { sock.getInputStream().read(buf) } catch (_: java.net.SocketTimeoutException) { 0 } catch (_: java.net.SocketException) { -1 }
                if (n < 0) kapandi = true
                if (n > 0) yaz(oturum.receive(buf.copyOf(n)))
                if (oturum.phase == PeerSession.Phase.AWAIT_SAS && sunucu.state.value.sas != null) {
                    sunucu.confirmSas(true); yaz(oturum.confirmSas(true))
                }
            }
        }

        init { yaz(oturum.start()) }
    }

    @Test fun ayniEsinYeniOturumuEskisiniDusururUnutulanBaglanamaz() {
        val dir = Files.createTempDirectory("nabiz-sunucu").toFile()
        val kimlik = Kimlik(dir)
        val sunucu = Sunucu(kimlik, Olcum(), onMessage = { _, _ -> })
        sunucu.start()
        try {
            val (priv, pub) = P256.generate()
            val es = EsId.of(pub)
            val ilk = Tel(sunucu, priv, pub, null)
            ilk.sur { kimlik.es(es)?.cihazId != null }
            assertEquals("tel-id", kimlik.es(es)?.cihazId)
            val ikinci = Tel(sunucu, priv, pub, kimlik.publicKey)
            ikinci.sur { ikinci.oturum.phase == PeerSession.Phase.READY }
            ilk.sur { false }
            assertTrue(ilk.kapandi)
            assertEquals(listOf(es), sunucu.bagliEsler())
            sunucu.forget(es)
            ikinci.sur { false }
            assertTrue(ikinci.kapandi)
            val geri = Tel(sunucu, priv, pub, kimlik.publicKey)
            geri.sur { false }
            assertTrue(geri.kapandi)
            assertNull(Kimlik(dir).pin())
            assertTrue(sunucu.bagliEsler().isEmpty())
            listOf(ilk, ikinci, geri).forEach { it.sock.close() }
        } finally {
            sunucu.stop()
            dir.deleteRecursively()
        }
    }

    @Test fun telefonEslesirVeStatsAlir() {
        val dir = Files.createTempDirectory("nabiz-sunucu").toFile()
        val kimlik = Kimlik(dir)
        val sunucu = Sunucu(kimlik, Olcum(), onMessage = { _, _ -> })
        sunucu.start()
        try {
            val (priv, pub) = P256.generate()
            val tel = PeerSession(
                PeerRole.TELEFON, P256.privateKeyFromRaw(priv), pub, "Tel", null, ByteArray(16) { 7 },
                PeerMessage.Hello("Tel", "1", 1, "tel-id", "android"),
            )
            val sock = Socket("127.0.0.1", sunucu.state.value.port).apply { soTimeout = 5000 }
            val out = sock.getOutputStream()
            fun handle(ev: List<PeerEvent>): List<PeerEvent> { ev.filterIsInstance<PeerEvent.Send>().forEach { out.write(it.bytes) }; out.flush(); return ev }
            handle(tel.start())
            val buf = ByteArray(65536)
            val got = ArrayList<PeerMessage>()
            var sasTel: String? = null
            val end = System.currentTimeMillis() + 8000
            while (System.currentTimeMillis() < end && got.none { it is PeerMessage.Stats }) {
                val sas = sunucu.state.value.sas
                if (sas != null && sasTel != null) { assertEquals(sasTel, sas); sunucu.confirmSas(true); handle(tel.confirmSas(true)).filterIsInstance<PeerEvent.Received>().forEach { got += it.message }; sasTel = null }
                val n = try { sock.getInputStream().read(buf) } catch (_: java.net.SocketTimeoutException) { 0 } catch (_: java.net.SocketException) { -1 }
                if (n < 0) break
                if (n == 0) continue
                for (e in handle(tel.receive(buf.copyOf(n)))) {
                    if (e is PeerEvent.SasRequired) sasTel = e.code
                    if (e is PeerEvent.Received) got += e.message
                }
                if (sasTel != null && sunucu.state.value.sas == null && tel.phase == PeerSession.Phase.AWAIT_SAS) Thread.sleep(50)
            }
            val hello = got.filterIsInstance<PeerMessage.Hello>().firstOrNull()
            assertNotNull(hello)
            assertTrue(hello!!.platform == "windows" || hello.platform == "linux")
            assertTrue(got.any { it is PeerMessage.Sub })
            assertTrue(got.any { it is PeerMessage.Stats })
            assertTrue(kimlik.pin()!!.pub.contentEquals(pub))
            assertEquals(Baglanti.BAGLI, sunucu.state.value.baglanti)
            sock.close()
        } finally {
            sunucu.stop()
            dir.deleteRecursively()
        }
    }
}
