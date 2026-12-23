package com.nabiz.android.peer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

/** docs/protokol.md bolum 25: taahhutlu ilk eslesme. */
class PeerSessionV2Test {
    private val mk = P256.generate()
    private val pk = P256.generate()
    private val nonce = ByteArray(16) { (it + 5).toByte() }

    private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)
    private fun oturum(role: PeerRole, pin: ByteArray? = null) = (if (role == PeerRole.MAC) mk else pk).let { k ->
        PeerSession(role, P256.privateKeyFromRaw(k.first), k.second, role.wire, pin, nonce, PeerMessage.Hello(role.wire, "1", 1, "id", "android"))
    }
    private fun cerceve(j: String) = PeerFraming.encode(j.toByteArray())
    private fun gonderilen(e: List<PeerEvent>) = e.filterIsInstance<PeerEvent.Send>().map { it.bytes }
    private fun json(b: ByteArray) = PeerJson.parse(String(b, 4, b.size - 4, Charsets.UTF_8)) as Map<*, *>
    private fun neden(e: List<PeerEvent>) = e.filterIsInstance<PeerEvent.Closed>().singleOrNull()?.reason
    private fun kodVar(e: List<PeerEvent>) = e.any { it is PeerEvent.SasRequired }
    private fun hsV2(taahhut: ByteArray, ek: String = "") =
        cerceve("""{"t":"hs","v":2,"rol":"telefon","pub":"${b64(pk.second)}","taahhut":"${b64(taahhut)}"$ek,"ad":"T"}""")
    private fun ac(n: ByteArray) = cerceve("""{"t":"hs.ac","nonce":"${b64(n)}"}""")
    private fun macHs(v: Int) = cerceve("""{"t":"hs","v":$v,"rol":"mac","pub":"${b64(mk.second)}","nonce":"${b64(nonce)}","ad":"M"}""")

    @Test fun vektor() {
        val f = generateSequence(java.io.File("").absoluteFile) { it.parentFile }.map { java.io.File(it, "docs/fixtures/vectors.json") }.first { it.exists() }
        val v = (PeerJson.parse(f.readText()) as Map<*, *>)["sasV2"] as Map<*, *>
        val h = { k: String -> hexToBytes(v[k] as String) }
        assertEquals(v["taahhut"], PeerTaahhut.hesapla(h("telefonPub"), h("telefonNonce")).toHexLower())
    }

    @Test fun sira() {
        val mac = oturum(PeerRole.MAC); val tel = oturum(PeerRole.TELEFON)
        assertTrue(mac.start().isEmpty())
        val hs = gonderilen(tel.start()).single()
        assertEquals(2, (json(hs)["v"] as Number).toInt())
        assertFalse(json(hs).containsKey("nonce"))
        val m1 = mac.receive(hs)
        assertFalse(kodVar(m1))
        assertFalse(json(gonderilen(m1).single()).containsKey("taahhut"))
        val t1 = tel.receive(gonderilen(m1).single())
        assertEquals("hs.ac", json(gonderilen(t1).single())["t"])
        val m2 = mac.receive(gonderilen(t1).single())
        assertEquals(t1.filterIsInstance<PeerEvent.SasRequired>().single().code, m2.filterIsInstance<PeerEvent.SasRequired>().single().code)
    }

    @Test fun yanlisNonceKodGostermedenKapatir() {
        val mac = oturum(PeerRole.MAC)
        mac.receive(hsV2(PeerTaahhut.hesapla(pk.second, nonce)))
        val e = mac.receive(ac(ByteArray(16)))
        assertEquals(CloseReason.CRYPTO, neden(e)); assertFalse(kodVar(e))
    }

    @Test fun surumDusurmeYok() {
        val e = oturum(PeerRole.TELEFON).receive(macHs(1))
        assertEquals(CloseReason.MAC_ESKI, neden(e)); assertTrue(gonderilen(e).isEmpty()); assertFalse(kodVar(e))
        val m = oturum(PeerRole.MAC).receive(gonderilen(oturum(PeerRole.TELEFON, mk.second).start()).single())
        assertEquals(CloseReason.TAAHHUTSUZ, neden(m)); assertFalse(kodVar(m))
    }

    @Test fun pinliTelefonV1Kalir() {
        val tel = oturum(PeerRole.TELEFON, mk.second); val mac = oturum(PeerRole.MAC, pk.second)
        val hs = gonderilen(tel.start()).single()
        assertEquals(1, (json(hs)["v"] as Number).toInt())
        val m = mac.receive(hs)
        assertTrue(m.any { it is PeerEvent.Ready })
        assertTrue(tel.receive(gonderilen(m).first()).any { it is PeerEvent.Ready })
    }

    @Test fun beklenmeyenCerceveKapatir() {
        val t = PeerTaahhut.hesapla(pk.second, nonce)
        assertEquals(CloseReason.PROTOCOL, neden(oturum(PeerRole.MAC).receive(hsV2(t, ""","nonce":"${b64(nonce)}""""))))
        assertEquals(CloseReason.PROTOCOL, neden(oturum(PeerRole.MAC).receive(ac(nonce))))
        val mac = oturum(PeerRole.MAC)
        mac.receive(hsV2(t))
        assertEquals(CloseReason.PROTOCOL, neden(mac.receive(hsV2(t))))
    }

    @Test fun onayBeklerkenMesajTavani() {
        val mac = oturum(PeerRole.MAC, pk.second); val tel = oturum(PeerRole.TELEFON)
        val m1 = mac.receive(gonderilen(tel.start()).single())
        val t1 = tel.receive(gonderilen(m1).single())
        gonderilen(mac.receive(gonderilen(t1).single())).forEach { tel.receive(it) }
        var son: List<PeerEvent> = emptyList()
        repeat(PeerSession.BEKLEYEN_ADET) { i -> if (neden(son) == null) son = gonderilen(mac.send(PeerMessage.Ping(i.toLong()))).flatMap { tel.receive(it) } }
        assertEquals(CloseReason.PROTOCOL, neden(son))
    }
}
