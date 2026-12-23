package com.nabiz.android.peer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Plan bolum 3: dinleyen rolde pinli kume + yeni es kabulu; esles.unut davranisi (protokol 26.4). */
class PeerSessionCokluTest {
    private class Uc(
        role: PeerRole, key: Pair<ByteArray, ByteArray>, seed: Int, qr: QrBaglam? = null, pin: ByteArray? = null,
        kume: List<ByteArray> = emptyList(), yeniEs: Boolean? = null,
    ) {
        val pub = key.second
        val events = ArrayList<PeerEvent>()
        private val priv = P256.privateKeyFromRaw(key.first)
        private val nonce = ByteArray(16) { (seed + it).toByte() }
        private val hello = PeerMessage.Hello(role.wire, "1", 1, "id-${role.wire}$seed", if (role == PeerRole.MAC) "mac" else "android")
        val session = if (yeniEs == null) PeerSession(role, priv, key.second, role.wire + seed, pin, nonce, hello, qr, kume)
        else PeerSession(role, priv, key.second, role.wire + seed, pin, nonce, hello, qr, kume, yeniEs)
        fun out(): List<ByteArray> = events.filterIsInstance<PeerEvent.Send>().map { it.bytes }.also { events.removeAll { e -> e is PeerEvent.Send } }
        fun alinan() = events.filterIsInstance<PeerEvent.Received>().map { it.message }
        fun kapandi(r: CloseReason) = events.any { it is PeerEvent.Closed && it.reason == r }
    }

    private fun pompa(a: Uc, b: Uc) = repeat(6) {
        for (x in a.out()) b.events += b.session.receive(x)
        for (x in b.out()) a.events += a.session.receive(x)
    }

    private fun basla(a: Uc, b: Uc) { a.events += a.session.start(); b.events += b.session.start(); pompa(a, b) }

    private val mk = P256.generate()
    private val t1 = P256.generate(); private val t2 = P256.generate(); private val t3 = P256.generate()

    @Test fun kumedekiHerPinliTelefonSasSizBaglanir() {
        for (t in listOf(t1, t2)) {
            val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second, t2.second), yeniEs = false)
            val tel = Uc(PeerRole.TELEFON, t, 2, pin = mk.second)
            basla(mac, tel)
            assertEquals(PeerSession.Phase.READY, mac.session.phase)
            assertTrue(mac.events.none { it is PeerEvent.SasRequired })
            assertArrayEquals(t.second, mac.session.peerKey)
        }
    }

    @Test fun kumedeOlmayanAnahtarYeniEsKapaliysaReddedilir() {
        val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second, t2.second), yeniEs = false)
        val tel = Uc(PeerRole.TELEFON, t3, 2)
        basla(mac, tel)
        assertTrue(mac.kapandi(CloseReason.KEY_CHANGED))
        assertTrue(mac.events.none { it is PeerEvent.SasRequired })
    }

    @Test fun kumedeOlmayanAnahtarYeniEsAcikkenKodAkisinaGirer() {
        val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second), yeniEs = true)
        val tel = Uc(PeerRole.TELEFON, t3, 2)
        basla(mac, tel)
        val m = mac.events.filterIsInstance<PeerEvent.SasRequired>().single().code
        assertEquals(m, tel.events.filterIsInstance<PeerEvent.SasRequired>().single().code)
        assertEquals(PeerSession.Phase.AWAIT_SAS, mac.session.phase)
    }

    @Test fun yeniEsAcikkenDeKumedekiAnahtarSasaGirmez() {
        val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second), yeniEs = true)
        val tel = Uc(PeerRole.TELEFON, t1, 2, pin = mk.second)
        basla(mac, tel)
        assertEquals(PeerSession.Phase.READY, mac.session.phase)
    }

    @Test fun pinsizTelefonTaahhutsuzGelirseKumeVarkenDeKapanir() {
        // Eski (v1) telefon: kumede degil, kod akisi yok.
        val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second), yeniEs = true)
        val tel = Uc(PeerRole.TELEFON, t3, 2, qr = QrBaglam(mk.second, ByteArray(16)))
        basla(mac, tel)
        assertTrue(mac.kapandi(CloseReason.TAAHHUTSUZ))
    }

    @Test fun eskiTekPinKurucusuAyniDavranir() {
        val mac = Uc(PeerRole.MAC, mk, 1, pin = t1.second)
        val tel = Uc(PeerRole.TELEFON, t2, 2)
        basla(mac, tel)
        assertTrue(mac.kapandi(CloseReason.KEY_CHANGED))
        assertNull(mac.session.peerKey)                                      // kapanan oturumda anahtar atanmadi
        val mac2 = Uc(PeerRole.MAC, mk, 1, pin = t1.second)
        val tel2 = Uc(PeerRole.TELEFON, t1, 2, pin = mk.second)
        basla(mac2, tel2)
        assertArrayEquals(t1.second, mac2.session.peerKey)
    }

    @Test fun pinliKumeVarkenYeniEsKabulVerilmezseKodPenceresiAcilmaz() {
        val mac = Uc(PeerRole.MAC, mk, 1, kume = listOf(t1.second))   // yeniEs varsayilani
        val tel = Uc(PeerRole.TELEFON, t3, 2)
        basla(mac, tel)
        assertTrue(mac.kapandi(CloseReason.KEY_CHANGED))
        assertTrue(mac.events.none { it is PeerEvent.SasRequired })
    }

    // esles.unut (protokol 26.4): karsi taraf eslesmeyi sildi. Oturum protokol hatasiyla KAPATILMAZ.
    @Test fun hazirOturumdaUnutOlarakIletilirVeKapanmaz() {
        val mac = Uc(PeerRole.MAC, mk, 1, pin = t1.second)
        val tel = Uc(PeerRole.TELEFON, t1, 2, pin = mk.second)
        basla(mac, tel)
        mac.events += mac.session.send(EslesUnut())
        pompa(mac, tel)
        assertTrue(tel.alinan().any { it is EslesUnut })
        assertEquals(PeerSession.Phase.READY, tel.session.phase)
        tel.events += tel.session.send(EslesUnut())
        pompa(mac, tel)
        assertTrue(mac.alinan().any { it is EslesUnut })
        assertEquals(PeerSession.Phase.READY, mac.session.phase)
    }

    @Test fun qrBeklerkenIlkMesajUnutOlursaOturumKapanmazVePinlemez() {
        val jeton = ByteArray(16) { (0xc0 + it).toByte() }
        val mac = Uc(PeerRole.MAC, mk, 1, pin = t1.second)    // test Mac'i telefonu pinli sayar (QR'i yalniz telefon tarafi bilir)
        val tel = Uc(PeerRole.TELEFON, t1, 2, QrBaglam(mk.second, jeton))
        basla(mac, tel)
        assertEquals(PeerSession.Phase.AWAIT_QR, tel.session.phase)
        mac.events += mac.session.send(EslesUnut())
        pompa(mac, tel)
        assertEquals(PeerSession.Phase.AWAIT_QR, tel.session.phase)          // kapanmadi
        assertTrue(tel.events.none { it is PeerEvent.Closed || it is PeerEvent.Paired })
        assertTrue(tel.alinan().none { it is EslesUnut })                    // onay gelmeden uygulamaya ulasmaz
        // sonra esles.tamam gelirse eslesme tamamlanir ve bekleyen unut ardindan iletilir
        mac.events += mac.session.send(EslesTamam())
        pompa(mac, tel)
        assertEquals(PeerSession.Phase.READY, tel.session.phase)
        val sira = tel.alinan().filter { it is EslesUnut || it is PeerMessage.Hello }
        assertTrue(sira.any { it is EslesUnut })
    }

    @Test fun qrBeklerkenUnutVeEslesRedReddeder() {
        val mac = Uc(PeerRole.MAC, mk, 1, pin = t1.second)
        val tel = Uc(PeerRole.TELEFON, t1, 2, QrBaglam(mk.second, ByteArray(16)))
        basla(mac, tel)
        mac.events += mac.session.send(EslesUnut())
        mac.events += mac.session.send(PeerMessage.Err("esles_red", ""))
        pompa(mac, tel)
        assertTrue(tel.kapandi(CloseReason.QR_REJECTED))
        assertTrue(tel.alinan().none { it is EslesUnut })
    }
}
