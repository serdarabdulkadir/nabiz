package com.nabiz.android.localsend

import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.FileAktarPartial
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.nio.file.Files
import java.util.Random
import java.util.concurrent.CopyOnWriteArrayList
import javax.net.ssl.SSLSocket

/** Ayni portta TLS + duz HTTP: gercek soketlerle, gercek istemci (`LsSendJob`) uzerinden. */
class LsTlsServerTest {
    private val dir: File = Files.createTempDirectory("lstls").toFile()
    private val inbox = File(dir, "gelen").apply { mkdirs() }
    private val identity = LsIdentityStore(File(dir, "kimlik"), { it.reversedArray() }, { it.reversedArray() }).loadOrCreate()

    @Volatile private var strict = false
    @Volatile private var askDelayMs = 0L
    private val listenerDowns = java.util.concurrent.atomic.AtomicInteger()
    private val askedFrom = CopyOnWriteArrayList<String>()
    private val finished = CopyOnWriteArrayList<Pair<LsEnd, List<String>>>()
    private val storage = object : AktarStorage {
        override fun freeBytes() = Long.MAX_VALUE / 2
        override fun partial(aid: String, f: AktarFile): AktarPartial = FileAktarPartial(inbox, f.ad, "${aid.take(6)}-${f.fid}")
    }
    private val events = object : LsReceiveEvents {
        override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>): Boolean {
            askedFrom += senderIp
            Thread.sleep(askDelayMs)
            return true
        }
        override fun progress(sessionId: String, doneBytes: Long) {}
        override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) { finished += end to locations }
    }
    private val core = LsReceiverCore({ LsInfo("Ben", identity.fingerprint, protocol = "https") }, storage, events)
    private val servers = ArrayList<LsServer>()

    private fun server(secure: Boolean = true, headMs: Long = 15_000, max: Int = 64, bodyMs: Long = 30_000): LsServer =
        LsServer(
            core, 0, tls = { if (secure) identity.serverContext() else null }, strict = { strict }, maxConnections = max,
            headTimeoutMs = headMs, bodyTimeoutMs = bodyMs, onListenerDown = { listenerDowns.incrementAndGet() },
        ).also { servers += it; assertTrue(it.start()) }

    /** `start` yazildiktan sonra 100 ms'de bir bayt damlatir; sunucunun kapatmasina dek gecen sure (ms). */
    private fun dripUntilClosed(s: LsServer, start: ByteArray): Long = Socket("127.0.0.1", s.boundPort).use { c ->
        c.soTimeout = 100
        val began = System.currentTimeMillis()
        c.getOutputStream().write(start)
        while (System.currentTimeMillis() - began < 8_000) {
            try {
                c.getOutputStream().write('a'.code)
                if (c.getInputStream().read() < 0) break
            } catch (_: java.net.SocketTimeoutException) {
            } catch (_: java.io.IOException) { break }
        }
        System.currentTimeMillis() - began
    }

    private fun answered(s: LsServer, host: String = "127.0.0.1"): Socket = Socket(host, s.boundPort).also {
        it.soTimeout = 5_000
        it.getOutputStream().write(infoRequest.toByteArray())
        assertTrue(it.getInputStream().readBytes().toString(Charsets.UTF_8).startsWith("HTTP/1.1 200"))
    }

    @After fun tearDown() {
        servers.forEach { it.stop() }
        dir.deleteRecursively()
    }

    private val data = ByteArray(5 * 1024 * 1024 + 123).also { Random(7).nextBytes(it) }

    private fun send(
        s: LsServer, protocol: String, fingerprint: String = identity.fingerprint, host: String = "127.0.0.1", payload: ByteArray = data,
    ): LsSendResult {
        val device = LsDevice(LsInfo("Ben", fingerprint, port = s.boundPort, protocol = protocol), host, 0L)
        val file = LsSendFile(AktarFile(0, "veri.bin", payload.size.toLong(), "application/octet-stream", null)) { ByteArrayInputStream(payload) }
        return LsSendJob(LsInfo("Gonderen", "gfp"), device, listOf(file)).run()
    }

    private fun received(): ByteArray {
        assertEquals(LsEnd.DONE, finished.last().first)
        return File(finished.last().second.single()).readBytes()
    }

    /** Ham HTTP istegi; yanitin tamami. */
    private fun raw(s: LsServer, request: String): String = Socket("127.0.0.1", s.boundPort).use {
        it.soTimeout = 10_000
        it.getOutputStream().write(request.toByteArray())
        it.getOutputStream().flush()
        it.getInputStream().readBytes().toString(Charsets.UTF_8)
    }

    private val infoRequest = "GET /api/localsend/v2/info HTTP/1.1\r\nHost: x\r\n\r\n"

    private fun waitFor(cond: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!cond() && System.currentTimeMillis() < end) Thread.sleep(20)
        assertTrue(cond())
    }

    @Test fun tlsUploadWithPinnedFingerprint() {
        val s = server()
        assertTrue(s.tlsActive)
        assertEquals(LsSendResult.Done, send(s, "https"))
        assertArrayEquals(data, received())
        // Buyuk/kucuk harf duyarsiz pin; ikinci aktarim da calisir.
        assertEquals(LsSendResult.Done, send(s, "https", identity.fingerprint.lowercase()))
        waitFor { s.mappedSources == 0 }
    }

    @Test fun wrongFingerprintIsRejected() {
        val s = server()
        val r = send(s, "https", "0".repeat(64))
        assertTrue(r is LsSendResult.Failed)
        assertEquals("Cihaz kimliği doğrulanamadı", (r as LsSendResult.Failed).detail)
        assertTrue(askedFrom.isEmpty())
        assertFalse(core.hasSession)
    }

    @Test fun infoOverTls() {
        val s = server()
        val c = LsTls.open(URL("https://127.0.0.1:${s.boundPort}/api/localsend/v2/info"), identity.fingerprint)
        c.connectTimeout = 5_000; c.readTimeout = 5_000
        assertEquals(200, c.responseCode)
        val info = LsJson.decodeInfoText(c.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }).first
        assertEquals(identity.fingerprint, info.fingerprint)
        assertEquals("https", info.protocol)
        c.disconnect()
    }

    @Test fun plainHttpOnSamePort() {
        val s = server()
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 200 OK"))
        assertEquals(LsSendResult.Done, send(s, "http"))
        assertArrayEquals(data, received())
    }

    @Test fun strictRejectsAllPlainButAllowsTlsWithoutRestart() {
        val s = server()
        strict = true
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 403"))
        assertTrue(raw(s, "BOZUK\r\n\r\n").startsWith("HTTP/1.1 403"))
        for (path in listOf("register", "prepare-upload", "upload?sessionId=a&fileId=0&token=t", "cancel")) {
            assertTrue(path, raw(s, "POST /api/localsend/v2/$path HTTP/1.1\r\nContent-Length: 4\r\n\r\nDATA").startsWith("HTTP/1.1 403"))
        }
        // Yanit, okunmamis govdeye ragmen istemciye ulasir.
        val big = "x".repeat(2 * 1024 * 1024)
        assertTrue(raw(s, "POST /api/localsend/v2/prepare-upload HTTP/1.1\r\nContent-Length: ${big.length}\r\n\r\n$big").startsWith("HTTP/1.1 403"))
        assertEquals(LsSendResult.Rejected, send(s, "http"))
        assertTrue(askedFrom.isEmpty())
        assertFalse(core.hasSession)
        assertTrue(inbox.listFiles().orEmpty().isEmpty())
        assertEquals(LsSendResult.Done, send(s, "https"))
        strict = false
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 200 OK"))
    }

    @Test fun firstByteDecidesModeWithoutCertificate() {
        val s = server(secure = false)
        assertFalse(s.tlsActive)
        // 0x16 -> TLS; sertifika yoksa baglanti yanitsiz kapanir.
        Socket("127.0.0.1", s.boundPort).use {
            it.soTimeout = 10_000
            it.getOutputStream().write(byteArrayOf(0x16, 3, 1, 0, 1, 0))
            val n = try { it.getInputStream().read() } catch (_: java.net.SocketException) { -1 }
            assertEquals(-1, n)
        }
        assertTrue(send(s, "https") is LsSendResult.Failed)
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 200 OK"))
        strict = true
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 403"))
    }

    @Test fun sourceIpSurvivesRelay() {
        val v6 = try { ServerSocket(0, 1, InetAddress.getByName("::1")).use { true } } catch (_: Exception) { false }
        assumeTrue(v6)
        val s = server()
        // Ic baglanti 127.0.0.1'den gelir; cekirdek ise asil istemci adresini (::1) gormeli (token / IP denetimi buna dayanir).
        assertEquals(LsSendResult.Done, send(s, "https", host = "::1", payload = byteArrayOf(1, 2, 3)))
        assertEquals(InetAddress.getByName("::1"), InetAddress.getByName(askedFrom.single()))
        assertNotEquals("127.0.0.1", askedFrom.single())
        waitFor { s.mappedSources == 0 }
    }

    @Test fun directInnerConnectionWithoutMappingIsRejected() {
        val s = server()
        assertNotEquals(-1, s.innerPort)
        val failed = try {
            (LsTls.socketFactory(identity.fingerprint).createSocket("127.0.0.1", s.innerPort) as SSLSocket).use {
                it.soTimeout = 5_000
                it.startHandshake()
                it.getOutputStream().write(infoRequest.toByteArray())
                it.getInputStream().read() < 0
            }
        } catch (_: java.io.IOException) { true }
        assertTrue(failed)
    }

    @Test fun idleConnectionDoesNotBlockOthersAndIsDropped() {
        // headMs gonderen baglantinin TLS el sikismasi + basligini da kapsar: yuk altinda 500 ms yetmiyordu.
        val s = server(headMs = 4_000)
        Socket("127.0.0.1", s.boundPort).use { idle ->
            assertEquals(LsSendResult.Done, send(s, "https", payload = byteArrayOf(9)))
            idle.soTimeout = 15_000      // sunucunun okuma siniri (30 sn) degil, baslik suresi dusurmeli
            assertEquals(-1, idle.getInputStream().read())
        }
    }

    @Test fun connectionLimitRejectsAndRecovers() {
        val s = server(headMs = 1_500, max = 1)
        Socket("127.0.0.1", s.boundPort).use {
            Thread.sleep(100)
            val second = try { raw(s, infoRequest) } catch (_: java.io.IOException) { "" }
            assertEquals("", second)
        }
        waitFor { try { raw(s, infoRequest).startsWith("HTTP/1.1 200") } catch (_: java.io.IOException) { false } }
    }

    @Test fun perIpLimitRejectsNinthAndRecovers() {
        val s = server()
        val idle = (1..8).map { Socket("127.0.0.1", s.boundPort) }
        try {
            Thread.sleep(200)
            assertEquals("", try { raw(s, infoRequest) } catch (_: java.io.IOException) { "" })
        } finally { idle.forEach { it.close() } }
        waitFor { try { raw(s, infoRequest).startsWith("HTTP/1.1 200") } catch (_: java.io.IOException) { false } }
    }

    @Test fun answeredConnectionsDoNotExhaustPerIpLimit() {
        val s = server()
        val open = ArrayList<Socket>()
        try {
            repeat(20) { open += answered(s); Thread.sleep(20) }      // istemci kapatmasa da yenileri alinir
        } finally { open.forEach { it.close() } }
    }

    @Test fun drippedHeaderHitsTotalDeadline() {
        val s = server(headMs = 700)
        assertTrue(dripUntilClosed(s, "GET /x HTTP/1.1\r\nX: ".toByteArray()) < 4_000)
        // TLS rolesi: yarim el sikisma kaydi damlatilir.
        assertTrue(dripUntilClosed(s, byteArrayOf(0x16, 3, 1, 0x40, 0)) < 4_000)
        strict = true
        assertTrue(dripUntilClosed(s, "GET /x HTTP/1.1\r\nX: ".toByteArray()) < 4_000)
        waitFor { s.mappedSources == 0 }
    }

    @Test fun drippedJsonBodyHitsTotalDeadlineAndFreesSlot() {
        val s = server(bodyMs = 700)
        val head = "POST /api/localsend/v2/prepare-upload HTTP/1.1\r\nContent-Length: 100000\r\n\r\n".toByteArray()
        repeat(3) { assertTrue(dripUntilClosed(s, head) < 4_000) }
        assertEquals(LsSendResult.Done, send(s, "https", payload = byteArrayOf(1)))
    }

    @Test fun approvalWaitIsNotCountedInDeadlines() {
        val s = server(headMs = 800, bodyMs = 800)
        askDelayMs = 1_800
        assertEquals(LsSendResult.Done, send(s, "https", payload = byteArrayOf(1, 2)))
        assertEquals(LsSendResult.Done, send(s, "http", payload = byteArrayOf(1, 2)))
    }

    @Test fun strictEnabledWhileApprovalPendingIsEnforced() {
        val s = server()
        askDelayMs = 600
        Thread { Thread.sleep(250); strict = true }.start()
        assertEquals(LsSendResult.Rejected, send(s, "http"))
        assertFalse(core.hasSession)
        assertTrue(inbox.listFiles().orEmpty().isEmpty())
        assertEquals(LsEnd.FAILED, finished.single().first)
        askDelayMs = 0
        assertEquals(LsSendResult.Done, send(s, "https"))      // 409 takilmasi yok
    }

    @Test fun deadTlsListenerIsReported() {
        val s = server()
        s.breakListener(secure = true)
        waitFor { listenerDowns.get() == 1 }
        assertTrue(s.running)
        assertFalse(s.tlsActive)
        assertTrue(raw(s, infoRequest).startsWith("HTTP/1.1 200 OK"))
    }

    @Test fun deadFrontListenerIsReported() {
        val s = server()
        s.breakListener(secure = false)
        waitFor { listenerDowns.get() == 1 }
        assertFalse(s.running)
        assertFalse(s.tlsActive)
    }

    @Test fun stopClosesConnectionsAndFreesPort() {
        val s = server()
        val port = s.boundPort
        val idle = Socket("127.0.0.1", port)
        val halfTls = Socket("127.0.0.1", port).apply { getOutputStream().write(byteArrayOf(0x16)) }
        waitFor { s.mappedSources == 1 }
        s.stop()
        for (c in listOf(idle, halfTls)) c.use {
            it.soTimeout = 5_000
            val n = try { it.getInputStream().read() } catch (e: java.net.SocketException) { -1 }
            assertEquals(-1, n)
        }
        assertFalse(s.running)
        waitFor { try { ServerSocket(port).close(); true } catch (_: java.io.IOException) { false } }
        assertTrue(s.start())          // yeniden baslatilabilir
    }
}
