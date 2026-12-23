package com.nabiz.android.localsend

import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.FileAktarPartial
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Kotuye kullanim sinirlari: mesgulken govde okunmaz, "yalniz sifreli" gecisi, protokol dusurme, liste ve hiz siniri. */
class LsHardeningTest {
    private val dir: File = Files.createTempDirectory("lshard").toFile()
    private val finished = ArrayList<LsEnd>()
    private val storage = object : AktarStorage {
        override fun freeBytes() = Long.MAX_VALUE / 2
        override fun partial(aid: String, f: AktarFile): AktarPartial = FileAktarPartial(dir, f.ad, "${aid.take(6)}-${f.fid}")
    }
    private val events = object : LsReceiveEvents {
        override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>) = true
        override fun progress(sessionId: String, doneBytes: Long) {}
        override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) { finished += end }
    }
    private val core = LsReceiverCore({ LsInfo("Ben", "selffp") }, storage, events)
    private val ip = "10.0.0.2"

    @After fun tearDown() { dir.deleteRecursively() }

    private fun req(path: String, q: Map<String, String> = emptyMap()) = LsHttpRequest("POST", "$LS_API/$path", q, emptyMap())
    private fun prepareBody(size: Long = 6) =
        ByteArrayInputStream(LsPrepare.encodeRequest(LsInfo("G", "gfp"), listOf(LsFile("a", "a.txt", size))).toByteArray())

    private fun open(): LsPrepareResponse {
        val r = core.handle(req("prepare-upload"), prepareBody(), ip)
        assertEquals(200, r.status)
        return LsPrepare.decodeResponse(r.body!!)
    }

    private fun uploadReq(s: LsPrepareResponse) =
        req("upload", mapOf("sessionId" to s.sessionId, "fileId" to "a", "token" to s.tokens.getValue("a")))

    private val unreadable = object : InputStream() {
        override fun read(): Int = throw AssertionError("govde okunmamali")
    }

    @Test fun busyPrepareDoesNotReadBody() {
        open()
        assertEquals(409, core.handle(req("prepare-upload"), unreadable, "10.0.0.3").status)
    }

    @Test fun concurrentPrepareBodiesAreLimited() {
        val reading = CountDownLatch(2)
        val release = CountDownLatch(1)
        val threads = (1..2).map {
            Thread {
                val slow = object : InputStream() {
                    override fun read(): Int { reading.countDown(); release.await(10, TimeUnit.SECONDS); return -1 }
                }
                core.handle(req("prepare-upload"), slow, ip)
            }.apply { start() }
        }
        assertTrue(reading.await(5, TimeUnit.SECONDS))
        assertEquals(409, core.handle(req("prepare-upload"), unreadable, ip).status)
        release.countDown()
        threads.forEach { it.join(5_000) }
        open()                       // yerler geri verildi
    }

    @Test fun strictDuringUploadBodyDiscardsAndReleases() {
        val s = open()
        var strict = false
        val body = object : InputStream() {
            var step = 0
            override fun read(): Int = -1
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (step == 2) return -1
                if (step++ == 1) strict = true
                "abc".toByteArray().copyInto(b, off)
                return 3
            }
        }
        assertEquals(403, core.handle(uploadReq(s), body, ip) { strict }.status)
        assertFalse(core.hasSession)
        assertEquals(listOf(LsEnd.FAILED), finished)
        assertTrue(dir.listFiles().orEmpty().isEmpty())
        open()
    }

    @Test fun refusedUploadFromOwnerReleasesSessionOnly() {
        val s = open()
        // Baska adres ya da yanlis token oturumu dusuremez.
        assertEquals(403, core.handle(uploadReq(s), unreadable, "10.9.9.9") { true }.status)
        val bad = req("upload", mapOf("sessionId" to s.sessionId, "fileId" to "a", "token" to "x"))
        assertEquals(403, core.handle(bad, unreadable, ip) { true }.status)
        assertEquals(403, core.handle(req("upload", mapOf("sessionId" to s.sessionId)), unreadable, ip) { true }.status)
        assertTrue(core.hasSession)
        assertEquals(403, core.handle(uploadReq(s), unreadable, ip) { true }.status)
        assertFalse(core.hasSession)
        open()
    }

    @Test fun liveHttpsEntryIsNotDowngraded() {
        val list = LsDeviceList("self", 60_000)
        val secure = LsInfo("Mac", "ABCD", protocol = "https", port = 53317)
        assertTrue(list.seen(secure, "10.0.0.5", 0))
        assertFalse(list.seen(secure.copy(protocol = "http", port = 1), "10.0.0.66", 30_000))
        assertFalse(list.seen(secure.copy(fingerprint = "abcd", protocol = "http"), "10.0.0.66", 40_000))
        val d = list.snapshot().single()
        assertEquals("https", d.info.protocol); assertEquals("10.0.0.5", d.ip); assertEquals(53317, d.info.port)
        assertEquals(0L, d.lastSeen)
        assertEquals(d, list.get("abcd"))
        // Suresi dolunca http kaydi kabul edilir; http -> https her zaman.
        assertTrue(list.seen(secure.copy(protocol = "http"), "10.0.0.66", 61_000))
        assertTrue(list.seen(secure, "10.0.0.5", 62_000))
    }

    @Test fun deviceListIsCapped() {
        val list = LsDeviceList("self", 60_000)
        repeat(100) { list.seen(LsInfo("d$it", "fp$it"), "10.0.0.1", 0) }
        assertEquals(64, list.snapshot().size)
        assertFalse(list.seen(LsInfo("yeni", "yeni"), "10.0.0.1", 1_000))
        assertTrue(list.seen(LsInfo("yeni", "yeni"), "10.0.0.1", 70_000))       // suresi dolanlar yer acar
        assertEquals(1, list.snapshot().size)
    }

    @Test fun replyRateLimit() {
        val l = LsRateLimit(5_000, 4)
        assertTrue(l.allow(0, "ip:1", "fp:a"))
        assertFalse(l.allow(100, "ip:1", "fp:b"))
        assertFalse(l.allow(100, "ip:2", "fp:a"))
        assertTrue(l.allow(100, "ip:2", "fp:b"))
        assertFalse(l.allow(200, "ip:3", "fp:c"))          // anahtar siniri
        assertTrue(l.allow(6_000, "ip:1", "fp:a"))
    }
}
