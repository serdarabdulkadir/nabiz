package com.nabiz.android.peer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** docs/protokol.md bolum 17: oda kimligi, sanal cerceve / kapatma, yerel-uzak secimi. */
class UzakOdaTest {
    private fun fixture(name: String): Map<*, *> {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/$name")
            if (f.isFile) return PeerJson.parse(f.readText()) as Map<*, *>
            dir = dir.parentFile
        }
        throw AssertionError("docs/fixtures/$name bulunamadi")
    }

    // Bolum 8 anahtarlariyla (docs/fixtures/vectors.json kdf) bagimsiz olarak hesaplanmis beklenen degerler.
    private val macPriv = "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"
    private val phonePriv = "2122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f40"
    private val macPub = "04515c3d6eb9e396b904d3feca7f54fdcd0cc1e997bf375dca515ad0a6c3b4035f4536be3a50f318fbf9a5475902a221502bef0d57e08c53b2cc0a56f17d9f9354"
    private val phonePub = "041f140146bfb1b251f84f4ddbe0d4cdcfd77afd984a9520e35794021f8312bb9eec995a08b1fa7704df3dcc0b50a9665263fb7711f95f9f8a449c5096e47c892b"

    private fun kimlik(priv: String, karsiPub: String): UzakOdaKimlik {
        val ortak = P256.ecdh(P256.privateKeyFromRaw(hexToBytes(priv)), P256.publicFromX963(hexToBytes(karsiPub)))
        return UzakOda.kimlik(ortak, hexToBytes(macPub), hexToBytes(phonePub))
    }

    @Test fun kimlikIkiTarafta_ayni_ve_vektorle_uyumlu() {
        val tel = kimlik(phonePriv, macPub)
        val mac = kimlik(macPriv, phonePub)
        assertEquals(mac.odaId, tel.odaId)
        assertEquals(mac.hostToken, tel.hostToken)
        assertEquals(24, tel.odaId.length)
        assertEquals(43, tel.hostToken.length)
        val v = fixture("vectors.json")["uzakOda"] as Map<*, *>
        assertEquals(v["odaId"], tel.odaId)
        assertEquals(v["hostToken"], tel.hostToken)
    }

    @Test fun kimlikOkmVektoru() {
        val v = fixture("vectors.json")["uzakOda"] as Map<*, *>
        val kdf = fixture("vectors.json")["kdf"] as Map<*, *>
        val salt = java.security.MessageDigest.getInstance("SHA-256").digest("nabiz/uzak-oda/v1".toByteArray())
        assertEquals(v["salt"], salt.toHexLower())
        val okm = hkdfSha256(hexToBytes(kdf["secret"] as String), salt, hexToBytes(v["info"] as String), 64)
        assertEquals(v["okm"], okm.toHexLower())
    }

    @Test fun misafirAdresi() {
        assertEquals("wss://x.dev/ws/ODA?r=g", UzakOda.misafirWs("https://x.dev/", "ODA"))
        assertEquals("ws://localhost:8787/ws/ODA?r=g", UzakOda.misafirWs("http://localhost:8787", "ODA"))
        assertNull(UzakOda.misafirWs("x.dev", "ODA"))
    }

    @Test fun kapatmaMesaji() {
        assertTrue(UzakOda.kapatmaMesaji(byteArrayOf(0xFF.toByte(), 0)))
        assertFalse(UzakOda.kapatmaMesaji(byteArrayOf(0xFF.toByte())))
        assertFalse(UzakOda.kapatmaMesaji(byteArrayOf(0xFF.toByte(), 1)))
        assertFalse(UzakOda.kapatmaMesaji(byteArrayOf(0, 0)))
        assertArrayEquals(byteArrayOf(0xFF.toByte(), 0), UzakOda.KAPAT)
    }

    // --- Secim mantigi (sahte saat) ---

    @Test fun yerelBulunduysaYerel() {
        var t = 0L
        val s = UzakSecim({ t })
        s.aramaBasladi()
        assertEquals(UzakYol.YEREL, s.karar(true, true, true, true, true))
    }

    @Test fun wifiVarsa_sekizSaniyeBekler() {
        var t = 1_000L
        val s = UzakSecim({ t })
        s.aramaBasladi()
        assertEquals(UzakYol.BEKLE, s.karar(false, true, true, true, true))
        t += 7_999
        assertEquals(UzakYol.BEKLE, s.karar(false, true, true, true, true))
        t += 1
        assertEquals(UzakYol.UZAK, s.karar(false, true, true, true, true))
    }

    @Test fun wifiYoksaHemenUzak() {
        val s = UzakSecim({ 5L })
        s.aramaBasladi()
        assertEquals(UzakYol.UZAK, s.karar(false, false, true, true, true))
    }

    @Test fun agYoksaPinsizVeyaKapaliysaUzakDegil() {
        var t = 0L
        val s = UzakSecim({ t })
        s.aramaBasladi()
        t = 60_000
        assertEquals(UzakYol.BEKLE, s.karar(false, false, false, true, true))   // ag yok
        assertEquals(UzakYol.BEKLE, s.karar(false, true, true, false, true))    // ayar kapali
        assertEquals(UzakYol.BEKLE, s.karar(false, true, true, true, false))    // pinsiz
    }

    @Test fun uzakBagliykenYerelBulunursaGecer() {
        val s = UzakSecim({ 0L })
        assertTrue(s.yerelGec(uzakBagli = true, yerelVar = true))
        assertFalse(s.yerelGec(uzakBagli = true, yerelVar = false))
        assertFalse(s.yerelGec(uzakBagli = false, yerelVar = true))
    }

    @Test fun beklemeSuresi() {
        assertEquals(2_000L, UzakSecim.beklemeMs(2_000, false))
        assertEquals(9_000L, UzakSecim.beklemeMs(2_000, true))
        assertEquals(30_000L, UzakSecim.beklemeMs(30_000, true))
    }
}
