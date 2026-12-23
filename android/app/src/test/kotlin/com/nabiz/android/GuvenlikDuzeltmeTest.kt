package com.nabiz.android

import com.nabiz.android.localsend.LsCountLimit
import com.nabiz.android.localsend.LsDuzHttpConnection
import com.nabiz.android.localsend.LsEnd
import com.nabiz.android.localsend.LsFile
import com.nabiz.android.localsend.LsHttpRequest
import com.nabiz.android.localsend.LsInfo
import com.nabiz.android.localsend.LsPrepare
import com.nabiz.android.localsend.LsReceiveEvents
import com.nabiz.android.localsend.LsReceiverCore
import com.nabiz.android.localsend.LsTls
import com.nabiz.android.localsend.LsYerelAg
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarNames
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarSpace
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.FileAktarPartial
import com.nabiz.android.peer.LinkVia
import com.nabiz.android.peer.MacSecimKurali
import com.nabiz.android.peer.MacService
import com.nabiz.android.ui.kumanda.KumandaEngel
import com.nabiz.android.ui.kumanda.KumandaKurali
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URL
import java.nio.file.Files
import kotlin.concurrent.thread

/** Guvenlik denetimi duzeltmeleri (2026-11-27): yerel ag karari, LocalSend hiz siniri, dosya adi temizligi, kurulumda otomatik SAS yok. */
class GuvenlikDuzeltmeTest {

    // --- Ozel / yerel IP karari -------------------------------------------------------------------------------------

    @Test fun yerelAgAraliklari() {
        for (ip in listOf("10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.254", "192.168.1.20", "100.64.0.1",
            "100.127.255.255", "169.254.10.10", "127.0.0.1", "localhost", "::1", "[fe80::1]", "fe80::1%wlan0", "fd12:3456::1",
            "::ffff:192.168.1.5")) {
            assertTrue(ip, LsYerelAg.yerelMi(ip))
        }
        for (ip in listOf("8.8.8.8", "172.15.255.255", "172.32.0.1", "192.169.0.1", "100.63.255.255", "100.128.0.1",
            "169.253.0.1", "0.0.0.0", "255.255.255.255", "224.0.0.167", "2001:4860::8888", "::ffff:8.8.8.8",
            "example.com", "10.0.0.1.nip.io", "", "256.1.1.1", "10.0.0", "010.0.0.01x")) {
            assertFalse(ip, LsYerelAg.yerelMi(ip))
        }
    }

    @Test fun duzHttpYerelDisiReddedilir() {
        try {
            LsTls.open(URL("http://8.8.8.8:53317/api/localsend/v2/info"), "")
            throw AssertionError("reddedilmeliydi")
        } catch (_: IOException) { }
        try {
            LsTls.open(URL("http://example.com:53317/api/localsend/v2/info"), "")
            throw AssertionError("reddedilmeliydi")
        } catch (_: IOException) { }
        assertTrue(LsTls.open(URL("http://192.168.1.2:53317/x"), "") is LsDuzHttpConnection)
    }

    @Test fun duzHttpIstemciGidipGelir() {
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { ss ->
            var istek = ""
            val t = thread {
                ss.accept().use { s ->
                    val ins = s.getInputStream().buffered()
                    val sb = StringBuilder()
                    while (!sb.endsWith("\r\n\r\n")) sb.append(ins.read().toChar())
                    val len = Regex("Content-Length: (\\d+)").find(sb)!!.groupValues[1].toInt()
                    val body = ByteArray(len).also { var o = 0; while (o < len) o += ins.read(it, o, len - o) }
                    istek = sb.toString() + String(body)
                    s.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".toByteArray())
                }
            }
            val c = LsTls.open(URL("http://127.0.0.1:${ss.localPort}/api/localsend/v2/register?a=1"), "")
            c.requestMethod = "POST"; c.doOutput = true; c.readTimeout = 3_000; c.connectTimeout = 3_000
            c.setRequestProperty("Content-Type", "application/json")
            val b = "{\"x\":1}".toByteArray()
            c.setFixedLengthStreamingMode(b.size)
            c.outputStream.use { it.write(b) }
            assertEquals(200, c.responseCode)
            assertEquals("ok", c.inputStream.use { String(it.readBytes()) })
            c.disconnect()
            t.join(3_000)
            assertTrue(istek, istek.startsWith("POST /api/localsend/v2/register?a=1 HTTP/1.1\r\n"))
            assertTrue(istek.contains("Content-Type: application/json\r\n"))
            assertTrue(istek.endsWith("{\"x\":1}"))
        }
    }

    // --- LocalSend prepare-upload hiz siniri ------------------------------------------------------------------------

    @Test fun sayacSiniriKayanPencere() {
        val l = LsCountLimit(6, 60_000)
        repeat(6) { assertTrue(l.allow(1_000L + it, "10.0.0.2")) }
        assertFalse(l.allow(2_000, "10.0.0.2"))
        assertTrue(l.allow(2_000, "10.0.0.3"))          // baska IP etkilenmez
        assertTrue(l.allow(61_000, "10.0.0.2"))         // ilk kayit pencereden cikti
        assertFalse(l.allow(61_000, "10.0.0.2"))         // pencerede yine 6 kayit
    }

    @Test fun prepareUploadDakikadaAltidan429() {
        val dir = Files.createTempDirectory("lsrate").toFile()
        val storage = object : AktarStorage {
            override fun freeBytes() = Long.MAX_VALUE / 2
            override fun partial(aid: String, f: AktarFile): AktarPartial = FileAktarPartial(dir, f.ad, "${aid.take(6)}-${f.fid}")
        }
        val events = object : LsReceiveEvents {
            override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>) = false
            override fun progress(sessionId: String, doneBytes: Long) {}
            override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) {}
        }
        val t = 0L
        val core = LsReceiverCore({ LsInfo("Ben", "selffp") }, storage, events, now = { t })
        val files = listOf(LsFile("1", "a.txt", 3, "text/plain", null, null))
        fun prep(ip: String) = core.handle(
            LsHttpRequest("POST", "/api/localsend/v2/prepare-upload", emptyMap(), emptyMap()),
            ByteArrayInputStream(LsPrepare.encodeRequest(LsInfo("Gonderen", "gfp"), files).toByteArray()), ip,
        ).status
        repeat(6) { assertEquals(403, prep("10.0.0.9")) }    // kullanici reddetti
        assertEquals(429, prep("10.0.0.9"))
        assertEquals(403, prep("10.0.0.10"))
    }

    @Test fun prepareBoyutTasmasiReddedilir() {
        val dir = Files.createTempDirectory("lsover").toFile()
        val storage = object : AktarStorage {
            override fun freeBytes() = 10L * 1024 * 1024 * 1024
            override fun partial(aid: String, f: AktarFile): AktarPartial = FileAktarPartial(dir, f.ad)
        }
        var soruldu = false
        val events = object : LsReceiveEvents {
            override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>): Boolean { soruldu = true; return true }
            override fun progress(sessionId: String, doneBytes: Long) {}
            override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) {}
        }
        val core = LsReceiverCore({ LsInfo("Ben", "selffp") }, storage, events)
        val files = listOf(LsFile("1", "a", Long.MAX_VALUE, "x/y", null, null), LsFile("2", "b", Long.MAX_VALUE, "x/y", null, null))
        val r = core.handle(
            LsHttpRequest("POST", "/api/localsend/v2/prepare-upload", emptyMap(), emptyMap()),
            ByteArrayInputStream(LsPrepare.encodeRequest(LsInfo("G", "gfp"), files).toByteArray()), "10.0.0.2",
        )
        assertEquals(400, r.status)
        assertFalse(soruldu)
    }

    @Test fun yerKontroluTasmaz() {
        assertNull(AktarSpace.guvenliToplam(listOf(Long.MAX_VALUE, 1)))
        assertNull(AktarSpace.guvenliToplam(listOf(-5, 10)))
        assertEquals(30L, AktarSpace.guvenliToplam(listOf(10, 20), beyan = 1))
        assertEquals(100L, AktarSpace.guvenliToplam(listOf(10, 20), beyan = 100))
        assertFalse(AktarSpace.enough(Long.MAX_VALUE, 1L shl 40))
    }

    // --- Dosya adi temizligi ----------------------------------------------------------------------------------------

    @Test fun dosyaAdiTemizligi() {
        assertEquals("passwd", AktarNames.sanitize("../../etc/passwd"))
        assertEquals("b.txt", AktarNames.sanitize("a\\..\\b.txt"))
        assertEquals("dosya", AktarNames.sanitize(".."))
        assertEquals("ab.txt", AktarNames.sanitize("a\u0000b.txt"))
        assertEquals("ab.txt", AktarNames.sanitize("a\u0007\u009fb.txt"))
        assertEquals("fotogpj.exe", AktarNames.sanitize("foto‮gpj.exe"))      // yon degistirme hilesi
        assertEquals("bashrc", AktarNames.sanitize(".bashrc"))                     // gizli ad olmaz
        assertEquals("nomedia", AktarNames.sanitize("...nomedia"))
        assertEquals("rapor", AktarNames.sanitize("rapor. . "))
        assertEquals("dosya", AktarNames.sanitize("   "))
        val uzun = AktarNames.sanitize("a".repeat(500) + ".jpeg")
        assertTrue(uzun.endsWith(".jpeg"))
        assertTrue(uzun.length <= 150)
        val cokBayt = AktarNames.sanitize("ğ".repeat(140) + ".pdf")                  // 2 bayt/karakter
        assertTrue(cokBayt.toByteArray(Charsets.UTF_8).size <= 200)
        assertTrue(cokBayt.endsWith(".pdf"))
        val emoji = AktarNames.sanitize("😀".repeat(80) + ".png")
        assertTrue(emoji.toByteArray(Charsets.UTF_8).size <= 200)
        assertFalse(Character.isHighSurrogate(emoji.removeSuffix(".png").last()))
    }

    // --- Kurulumda otomatik pinsiz baglanti / SAS yok ---------------------------------------------------------------

    private fun mac(id: String) = MacService("svc-$id", id, "Mac $id", InetAddress.getLoopbackAddress(), 1)

    @Test fun kurulumdaPinsizOtomatikSecimYok() {
        val list = listOf(mac("a"), mac("b"))
        assertNull(MacSecimKurali.sec(list, pinId = null, pref = null, pinsizOtomatik = false))
        assertEquals("a", MacSecimKurali.sec(list, null, null, pinsizOtomatik = true)?.id)
        // Kullanici listeden secti: kurulumda da baglanir.
        assertEquals("b", MacSecimKurali.sec(list, null, pref = "b", pinsizOtomatik = false)?.id)
        // Pinliyken yalniz pinli Mac (bayrak etkisiz).
        assertEquals("b", MacSecimKurali.sec(list, pinId = "b", pref = null, pinsizOtomatik = false)?.id)
        assertEquals("b", MacSecimKurali.sec(list, pinId = "b", pref = "a", pinsizOtomatik = true)?.id)
        assertNull(MacSecimKurali.sec(list, pinId = "c", pref = null, pinsizOtomatik = true))
    }

    // --- Kumanda engeli ---------------------------------------------------------------------------------------------

    @Test fun kumandaEngeli() {
        assertEquals(KumandaEngel.BAGLI_DEGIL, KumandaKurali.engel(false, true, LinkVia.LOCAL, false))
        assertEquals(KumandaEngel.MAC_KILITLI, KumandaKurali.engel(true, true, LinkVia.LOCAL, true))
        assertEquals(KumandaEngel.MAC_KILITLI, KumandaKurali.engel(true, false, LinkVia.RELAY, true))
        assertEquals(KumandaEngel.KAPALI_YEREL, KumandaKurali.engel(true, false, LinkVia.LOCAL, false))
        assertEquals(KumandaEngel.KAPALI_UZAK, KumandaKurali.engel(true, false, LinkVia.RELAY, false))
        assertEquals(KumandaEngel.KAPALI_UZAK, KumandaKurali.engel(true, false, LinkVia.REMOTE, false))
        assertNull(KumandaKurali.engel(true, true, LinkVia.LOCAL, false))
        assertNull(KumandaKurali.engel(true, null, LinkVia.LOCAL, false))
    }
}
