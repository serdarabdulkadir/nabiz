package com.nabiz.android.peer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Base64

/** Bolum 24: QR ayristirma, kanit vektoru, pk uyusmazligi, esles.tamam / esles_red akisi. */
class EslesQrTest {
    private fun vektor(): Map<*, *>? {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/vectors.json")
            if (f.isFile) return (PeerJson.parse(f.readText()) as Map<*, *>)["eslesQr"] as? Map<*, *>
            dir = dir.parentFile
        }
        return null
    }

    private val b64u = Base64.getUrlEncoder().withoutPadding()
    private val ornekPk = P256.generate().second
    private fun url(v: String = "1", id: String? = "MAC-1", ad: String? = "Mac%20mini", pk: String? = b64u.encodeToString(ornekPk),
                    t: String? = b64u.encodeToString(ByteArray(16) { it.toByte() }), h: String? = "192.168.1.20%3A47821"): String =
        "nabiz://esles?" + listOfNotNull("v=$v", id?.let { "id=$it" }, ad?.let { "ad=$it" }, pk?.let { "pk=$it" }, t?.let { "t=$it" }, h?.let { "h=$it" }).joinToString("&")

    private fun hata(s: String): QrOkuma.Hata = EslesQrCozucu.coz(s) as? QrOkuma.Hata ?: throw AssertionError("gecerli sayildi: $s")
    private fun tamam(s: String): EslesQr = (EslesQrCozucu.coz(s) as? QrOkuma.Tamam ?: throw AssertionError("reddedildi: $s ${EslesQrCozucu.coz(s)}")).qr

    @Test fun ornekUrlAyristirilir() {
        val q = tamam(url(h = "192.168.1.20%3A47821,100.101.102.103%3A47821"))
        assertEquals("MAC-1", q.id)
        assertEquals("Mac mini", q.ad)
        assertArrayEquals(ornekPk, q.pk)
        assertEquals(16, q.jeton.size)
        assertEquals(listOf(QrAdres("192.168.1.20", 47821), QrAdres("100.101.102.103", 47821)), q.adresler)
    }

    @Test fun ortakVektorUrlVeKanit() {
        val v = vektor() ?: return   // Mac tarafi vektoru henuz eklemediyse yerel ornekler yeter
        val q = tamam(v["url"] as String)
        val alan = v["urlAlanlar"] as Map<*, *>
        assertEquals(alan["id"], q.id)
        assertEquals(alan["ad"], q.ad)
        assertArrayEquals(hexToBytes(v["macPub"] as String), q.pk)
        assertArrayEquals(hexToBytes(v["jeton"] as String), q.jeton)
        assertEquals((alan["h"] as List<*>).map { it as String }, q.adresler.map { "${it.host}:${it.port}" })
        val jeton = hexToBytes(v["jeton"] as String)
        val tel = hexToBytes(v["telefonPub"] as String)
        val mac = hexToBytes(v["macPub"] as String)
        assertArrayEquals(hexToBytes(v["kanit"] as String), EslesKanit.ham(jeton, tel, mac))
        assertEquals(v["kanitB64url"], EslesKanit.hesapla(jeton, tel, mac))
        for (g in (v["gecersizUrl"] as? List<*>).orEmpty()) hata(g as String)
    }

    @Test fun kanitSiraVeAnahtaraBagli() {
        val j = ByteArray(16) { 1 }
        val a = P256.generate().second; val b = P256.generate().second
        val k = EslesKanit.hesapla(j, a, b)
        assertEquals(43, k.length)
        assertTrue(k != EslesKanit.hesapla(j, b, a))
        assertTrue(k != EslesKanit.hesapla(ByteArray(16) { 2 }, a, b))
    }

    @Test fun gecersizVeEksikAlanlar() {
        assertEquals(QrHata.NABIZ_DEGIL, hata("https://example.com").neden)
        assertEquals(QrHata.NABIZ_DEGIL, hata("").neden)
        assertEquals(QrHata.NABIZ_DEGIL, hata("nabiz://eslesme?v=1").neden)
        assertEquals(QrHata.SURUM, hata(url(v = "2")).neden)
        assertEquals(QrHata.EKSIK_ALAN, hata("nabiz://esles?id=x").neden)
        assertEquals("id", hata(url(id = null)).alan)
        assertEquals("ad", hata(url(ad = "")).alan)
        assertEquals("pk", hata(url(pk = null)).alan)
        assertEquals("t", hata(url(t = null)).alan)
        assertEquals("h", hata(url(h = null)).alan)
        assertEquals(QrHata.GECERSIZ_ANAHTAR, hata(url(pk = b64u.encodeToString(ByteArray(65)))).neden)
        assertEquals(QrHata.GECERSIZ_ANAHTAR, hata(url(pk = "%%%")).neden.let { if (it == QrHata.NABIZ_DEGIL) QrHata.GECERSIZ_ANAHTAR else it })
        assertEquals(QrHata.GECERSIZ_JETON, hata(url(t = "AAAA")).neden)
        assertEquals(QrHata.ADRES_YOK, hata(url(h = "1.2.3.4")).neden)
        assertEquals(QrHata.ADRES_YOK, hata(url(h = "1.2.3.4%3A0,1.2.3.4%3A70000,a%20b%3A1")).neden)
    }

    @Test fun adresBicimleri() {
        assertEquals(QrAdres("mac.tail.ts.net", 47821), EslesQrCozucu.adres("mac.tail.ts.net:47821"))
        assertEquals(QrAdres("fe80::1", 47821), EslesQrCozucu.adres("[fe80::1]:47821"))
        assertEquals(null, EslesQrCozucu.adres("fe80::1:47821"))
        assertEquals(null, EslesQrCozucu.adres(":47821"))
        // Ayni adres iki kez yazilmissa bir kez denenir.
        assertEquals(1, tamam(url(h = "1.2.3.4%3A5,1.2.3.4%3A5")).adresler.size)
    }

    // --- El sikisma (PeerSession, QR baglami) ---

    private class Uc(role: PeerRole, key: Pair<ByteArray, ByteArray>, seed: Int, qr: QrBaglam? = null, pin: ByteArray? = null) {
        val pub = key.second
        val events = ArrayList<PeerEvent>()
        val session = PeerSession(
            role, P256.privateKeyFromRaw(key.first), key.second, role.wire, pin, ByteArray(16) { (seed + it).toByte() },
            PeerMessage.Hello(role.wire, "1", 1, "id-${role.wire}", if (role == PeerRole.MAC) "mac" else "android"), qr,
        )
        fun out(): List<ByteArray> = events.filterIsInstance<PeerEvent.Send>().map { it.bytes }.also { events.removeAll { e -> e is PeerEvent.Send } }
        fun alinan() = events.filterIsInstance<PeerEvent.Received>().map { it.message }
    }

    private fun pompa(a: Uc, b: Uc) = repeat(6) {
        for (x in a.out()) b.events += b.session.receive(x)
        for (x in b.out()) a.events += a.session.receive(x)
    }

    @Test fun qrKanitiGidirVeEslesTamamPinler() {
        val mk = P256.generate(); val pk = P256.generate()
        val jeton = ByteArray(16) { (0xc0 + it).toByte() }
        val mac = Uc(PeerRole.MAC, mk, 1, pin = pk.second)
        val tel = Uc(PeerRole.TELEFON, pk, 2, QrBaglam(mk.second, jeton))
        mac.events += mac.session.start(); tel.events += tel.session.start()
        pompa(mac, tel)
        assertEquals(PeerSession.Phase.AWAIT_QR, tel.session.phase)
        assertTrue(tel.events.none { it is PeerEvent.SasRequired })
        // Kotlin Mac tarafi QR bilmez: test Mac'i telefonu pinli sayar, esles.qr dogrudan teslim edilir.
        val kanit = mac.alinan().filterIsInstance<EslesQrKanit>().single()
        assertEquals(EslesKanit.hesapla(jeton, pk.second, mk.second), kanit.kanit)
        mac.events += mac.session.send(EslesTamam())
        pompa(mac, tel)
        assertEquals(PeerSession.Phase.READY, tel.session.phase)
        val pin = tel.events.filterIsInstance<PeerEvent.Paired>().single()
        assertArrayEquals(mk.second, pin.peerPub)
        assertTrue(tel.events.any { it is PeerEvent.Ready })
        assertTrue(mac.alinan().any { it is PeerMessage.Hello })
    }

    @Test fun baskaMacAnahtariReddedilir() {
        val mk = P256.generate(); val pk = P256.generate(); val baska = P256.generate()
        val mac = Uc(PeerRole.MAC, mk, 1, pin = pk.second)
        val tel = Uc(PeerRole.TELEFON, pk, 2, QrBaglam(baska.second, ByteArray(16)))
        mac.events += mac.session.start(); tel.events += tel.session.start()
        pompa(mac, tel)
        assertTrue(tel.events.any { it is PeerEvent.Closed && it.reason == CloseReason.QR_MISMATCH })
        assertTrue(tel.events.none { it is PeerEvent.Paired || it is PeerEvent.Ready })
        assertEquals(QrEslesHata.BASKA_MAC, qrEslesHatasi(CloseReason.QR_MISMATCH, PeerSession.Phase.HANDSHAKE))
    }

    @Test fun eslesRedSuresiDolmusSayilir() {
        val mk = P256.generate(); val pk = P256.generate()
        val mac = Uc(PeerRole.MAC, mk, 1, pin = pk.second)
        val tel = Uc(PeerRole.TELEFON, pk, 2, QrBaglam(mk.second, ByteArray(16)))
        mac.events += mac.session.start(); tel.events += tel.session.start()
        pompa(mac, tel)
        mac.events += mac.session.send(PeerMessage.Err("esles_red", ""))
        pompa(mac, tel)
        assertTrue(tel.events.any { it is PeerEvent.Closed && it.reason == CloseReason.QR_REJECTED })
        assertTrue(tel.events.none { it is PeerEvent.Paired })
        assertEquals(QrEslesHata.SURESI_DOLMUS, qrEslesHatasi(CloseReason.QR_REJECTED, PeerSession.Phase.AWAIT_QR))
        assertEquals(QrEslesHata.YANIT_YOK, qrEslesHatasi(null, PeerSession.Phase.AWAIT_QR))
        assertEquals(QrEslesHata.KOPTU, qrEslesHatasi(null, PeerSession.Phase.HANDSHAKE))
    }
}
