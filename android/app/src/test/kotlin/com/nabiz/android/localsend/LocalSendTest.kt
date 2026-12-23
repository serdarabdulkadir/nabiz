package com.nabiz.android.localsend

import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.FileAktarPartial
import com.nabiz.android.peer.PeerProtocolException
import com.nabiz.android.peer.toHexLower
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest

class LocalSendTest {
    private val me = LsInfo("Pixel", "aabbccddeeff00112233445566778899", deviceModel = "Pixel 9", deviceType = "mobile")
    private val peer = LsInfo("Laptop", "ffeeddccbbaa", deviceType = "desktop", protocol = "https")

    // --- JSON ---------------------------------------------------------------------------------------------------

    @Test fun infoAndAnnounceRoundTrip() {
        val (i, a) = LsJson.decodeInfoText(LsJson.encodeInfo(me, true))
        assertEquals(me, i)
        assertEquals(true, a)
        val (i2, a2) = LsJson.decodeInfoText(LsJson.encodeInfo(peer))
        assertEquals("https", i2.protocol)
        assertNull(a2)
        // protocol yoksa https varsayilir, port yoksa 53317
        val (i3, _) = LsJson.decodeInfoText("""{"alias":"X","fingerprint":"f"}""")
        assertEquals("https", i3.protocol); assertEquals(LS_PORT, i3.port); assertEquals("2.0", i3.version)
    }

    @Test fun infoMissingFieldsIsProtocolError() {
        try { LsJson.decodeInfoText("""{"alias":"X"}"""); fail() } catch (_: PeerProtocolException) { }
    }

    @Test fun prepareRequestRoundTrip() {
        val files = listOf(
            LsFile("0", "a.jpg", 10, "image/jpeg", "abcd", 1_700_000_000L),
            LsFile("1", "b.bin", 5),
        )
        val req = LsPrepare.decodeRequest(LsPrepare.encodeRequest(me, files))
        assertEquals(me.copy(), req.info)
        assertEquals(files, req.files.sortedBy { it.id })
    }

    @Test fun prepareRequestTolerantAndIso() {
        val txt = """{"info":{"alias":"A","fingerprint":"f","version":"2.1","protocol":"http"},
          "files":{"x":{"id":"x","fileName":"n.txt","size":3,"fileType":"text","sha256":"ABCD","preview":"zz",
          "metadata":{"modified":"2023-05-01T10:20:30.000+02:00","accessed":"bad"}}}}"""
        val r = LsPrepare.decodeRequest(txt)
        val f = r.files.single()
        assertEquals("application/octet-stream", f.fileType)      // MIME degil -> varsayilan
        assertEquals("abcd", f.sha256)
        assertEquals(1_682_929_230L, f.modifiedSec)
        assertNull(LsPrepare.parseIso("kotu"))
    }

    @Test fun prepareRequestBadIsError() {
        for (bad in listOf("[]", "{}", """{"info":{"alias":"A","fingerprint":"f"},"files":{"0":{"id":"0","size":1}}}""", "not json")) {
            try { LsPrepare.decodeRequest(bad); fail(bad) } catch (_: PeerProtocolException) { }
        }
    }

    @Test fun prepareResponseRoundTrip() {
        val r = LsPrepare.decodeResponse(LsPrepare.encodeResponse("sid", mapOf("0" to "t0", "1" to "t1")))
        assertEquals("sid", r.sessionId)
        assertEquals(mapOf("0" to "t0", "1" to "t1"), r.tokens)
    }

    // --- HTTP ----------------------------------------------------------------------------------------------------

    @Test fun httpRequestParse() {
        val raw = "POST /api/localsend/v2/upload?sessionId=a%20b&fileId=0&token=t HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\nX-Foo:  bar \r\n\r\nDATA"
        val ins = ByteArrayInputStream(raw.toByteArray())
        val req = LsHttp.readRequest(ins)!!
        assertEquals("POST", req.method)
        assertEquals("/api/localsend/v2/upload", req.path)
        assertEquals("a b", req.query["sessionId"])
        assertEquals("bar", req.headers["x-foo"])
        assertEquals(4L, req.contentLength)
        assertEquals("DATA", LsHttp.readText(LsHttp.bodyStream(ins, req), 100))
    }

    @Test fun httpBadRequestLine() {
        try { LsHttp.readRequest(ByteArrayInputStream("GARBAGE\r\n\r\n".toByteArray())); fail() } catch (_: java.io.IOException) { }
        assertNull(LsHttp.readRequest(ByteArrayInputStream(ByteArray(0))))
    }

    @Test fun httpChunkedBody() {
        val raw = "POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;ext=1\r\n world\r\n0\r\n\r\n"
        val ins = ByteArrayInputStream(raw.toByteArray())
        val req = LsHttp.readRequest(ins)!!
        assertTrue(req.chunked)
        assertEquals("hello world", LsHttp.readText(LsHttp.bodyStream(ins, req), 100))
    }

    @Test fun httpBodyTruncatedFails() {
        val ins = ByteArrayInputStream("POST /x HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".toByteArray())
        val req = LsHttp.readRequest(ins)!!
        try { LsHttp.readText(LsHttp.bodyStream(ins, req), 100); fail() } catch (_: java.io.IOException) { }
    }

    @Test fun httpResponseWrite() {
        val out = ByteArrayOutputStream()
        LsHttp.write(out, LsHttpResponse.json(200, "{}"))
        val s = out.toString("UTF-8")
        assertTrue(s.startsWith("HTTP/1.1 200 OK\r\n"))
        assertTrue(s.contains("Content-Length: 2\r\n"))
        assertTrue(s.endsWith("\r\n\r\n{}"))
        val o2 = ByteArrayOutputStream()
        LsHttp.write(o2, LsHttpResponse(204))
        assertTrue(o2.toString("UTF-8").contains("Content-Length: 0"))
    }

    // --- Cihaz listesi / TLS -------------------------------------------------------------------------------------

    @Test fun deviceListTtlAndSelf() {
        val l = LsDeviceList("self", 60_000)
        assertFalse(l.seen(LsInfo("Ben", "self"), "1.1.1.1", 0))
        assertTrue(l.seen(peer, "10.0.0.2", 1_000))
        assertFalse(l.seen(peer, "10.0.0.2", 30_000))          // yenilendi
        assertFalse(l.prune(80_000))                           // 50 sn
        assertEquals(1, l.snapshot().size)
        assertTrue(l.prune(95_000))                            // 65 sn
        assertTrue(l.snapshot().isEmpty())
    }

    @Test fun fingerprintMatchCaseInsensitive() {
        val der = byteArrayOf(1, 2, 3, 4)
        val fp = MessageDigest.getInstance("SHA-256").digest(der).toHexLower()
        assertTrue(LsTls.matches(fp, der))
        assertTrue(LsTls.matches(fp.uppercase(), der))
        assertFalse(LsTls.matches("00$fp".take(64), der))
        assertFalse(LsTls.matches("", der))
    }

    // --- Alici cekirdegi -----------------------------------------------------------------------------------------

    private class Env(val dir: File, var accept: Boolean = true) {
        val finished = ArrayList<Triple<String, LsEnd, List<String>>>()
        val asked = ArrayList<List<AktarFile>>()
        val storage = object : AktarStorage {
            override fun freeBytes() = Long.MAX_VALUE / 2
            override fun partial(aid: String, f: AktarFile): AktarPartial = FileAktarPartial(dir, f.ad, "${aid.take(6)}-${f.fid}")
        }
        val events = object : LsReceiveEvents {
            override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>): Boolean { asked += files; return accept }
            override fun progress(sessionId: String, doneBytes: Long) {}
            override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) { finished += Triple(sessionId, end, locations) }
        }
        var t = 0L
        val core = LsReceiverCore({ LsInfo("Ben", "selffp") }, storage, events, now = { t })

        fun req(method: String, path: String, q: Map<String, String> = emptyMap()) = LsHttpRequest(method, "/api/localsend/v2/$path", q, emptyMap())
        fun prepare(files: List<LsFile>, ip: String = "10.0.0.2"): LsHttpResponse =
            core.handle(req("POST", "prepare-upload"), ByteArrayInputStream(LsPrepare.encodeRequest(LsInfo("Gonderen", "gfp"), files).toByteArray()), ip)
        fun upload(sid: String, fid: String, tok: String, data: ByteArray, ip: String = "10.0.0.2") =
            core.handle(req("POST", "upload", mapOf("sessionId" to sid, "fileId" to fid, "token" to tok)), ByteArrayInputStream(data), ip)
    }

    private fun env(): Env = Env(Files.createTempDirectory("lstest").toFile())
    private fun sha(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).toHexLower()

    @Test fun infoEndpoint() {
        val e = env()
        val r = e.core.handle(e.req("GET", "info"), ByteArrayInputStream(ByteArray(0)), "1.2.3.4")
        assertEquals(200, r.status)
        assertEquals("Ben", LsJson.decodeInfoText(r.body!!).first.alias)
    }

    @Test fun registerCallsBackAndReturnsSelf() {
        var got: Pair<LsInfo, String>? = null
        val e = env()
        val core = LsReceiverCore({ LsInfo("Ben", "selffp") }, e.storage, e.events, onRegister = { i, ip -> got = i to ip })
        val r = core.handle(e.req("POST", "register"), ByteArrayInputStream(LsJson.encodeInfo(peer).toByteArray()), "10.0.0.9")
        assertEquals(200, r.status)
        assertEquals("Laptop", got!!.first.alias); assertEquals("10.0.0.9", got!!.second)
    }

    @Test fun uploadHappyPathAndSessionReleased() {
        val e = env()
        val data = "merhaba".toByteArray()
        val r = e.prepare(listOf(LsFile("f1", "not.txt", data.size.toLong(), "text/plain", sha(data), 1_700_000_000L)))
        assertEquals(200, r.status)
        val res = LsPrepare.decodeResponse(r.body!!)
        assertEquals(1, e.asked.size)
        assertEquals(1_700_000_000L, e.asked[0][0].degisme)
        val u = e.upload(res.sessionId, "f1", res.tokens.getValue("f1"), data)
        assertEquals(200, u.status)
        assertEquals(LsEnd.DONE, e.finished.single().second)
        val loc = e.finished.single().third.single()
        assertEquals("merhaba", File(loc).readText())
        assertFalse(e.core.hasSession)
        assertEquals(200, e.prepare(listOf(LsFile("f1", "x.txt", 1))).status)   // yeni oturum acilabilir
    }

    @Test fun secondPrepareWhileBusyIs409() {
        val e = env()
        assertEquals(200, e.prepare(listOf(LsFile("a", "a.txt", 1))).status)
        assertEquals(409, e.prepare(listOf(LsFile("b", "b.txt", 1))).status)
    }

    @Test fun staleSessionIsReplaced() {
        val e = env()
        assertEquals(200, e.prepare(listOf(LsFile("a", "a.txt", 1))).status)
        e.t += 6 * 60_000L
        assertEquals(200, e.prepare(listOf(LsFile("b", "b.txt", 1))).status)
        assertEquals(LsEnd.FAILED, e.finished.single().second)
    }

    @Test fun userRejectIs403AndFreesSession() {
        val e = env()
        e.accept = false
        assertEquals(403, e.prepare(listOf(LsFile("a", "a.txt", 1))).status)
        assertFalse(e.core.hasSession)
        e.accept = true
        assertEquals(200, e.prepare(listOf(LsFile("a", "a.txt", 1))).status)
    }

    @Test fun emptyFilesIs204AndBadBodyIs400() {
        val e = env()
        assertEquals(204, e.prepare(emptyList()).status)
        val r = e.core.handle(e.req("POST", "prepare-upload"), ByteArrayInputStream("zzz".toByteArray()), "1.1.1.1")
        assertEquals(400, r.status)
    }

    @Test fun tokenAndParameterChecks() {
        val e = env()
        val res = LsPrepare.decodeResponse(e.prepare(listOf(LsFile("a", "a.txt", 1))).body!!)
        val tok = res.tokens.getValue("a")
        assertEquals(403, e.upload(res.sessionId, "a", "yanlis", byteArrayOf(1)).status)
        assertEquals(403, e.upload("baska", "a", tok, byteArrayOf(1)).status)
        assertEquals(403, e.upload(res.sessionId, "a", tok, byteArrayOf(1), ip = "10.9.9.9").status)   // baska IP
        assertEquals(403, e.upload(res.sessionId, "zz", tok, byteArrayOf(1)).status)
        assertEquals(400, e.core.handle(e.req("POST", "upload", mapOf("sessionId" to res.sessionId)), ByteArrayInputStream(ByteArray(0)), "10.0.0.2").status)
        assertEquals(200, e.upload(res.sessionId, "a", tok, byteArrayOf(1)).status)
    }

    @Test fun shaMismatchIs422AndNoFileLeft() {
        val e = env()
        val data = "abc".toByteArray()
        val res = LsPrepare.decodeResponse(e.prepare(listOf(LsFile("a", "a.txt", 3, sha256 = sha("xyz".toByteArray())))).body!!)
        assertEquals(422, e.upload(res.sessionId, "a", res.tokens.getValue("a"), data).status)
        assertTrue(e.finished.isEmpty())
        assertTrue(e.dir.listFiles().orEmpty().none { !it.name.endsWith(".nabizpart") || it.length() > 0 })
        assertTrue(e.core.hasSession)       // istemci yeniden deneyebilir
    }

    @Test fun sizeMismatchIs400() {
        val e = env()
        val res = LsPrepare.decodeResponse(e.prepare(listOf(LsFile("a", "a.txt", 5))).body!!)
        assertEquals(400, e.upload(res.sessionId, "a", res.tokens.getValue("a"), "abc".toByteArray()).status)
    }

    @Test fun cancelEndsSession() {
        val e = env()
        val res = LsPrepare.decodeResponse(e.prepare(listOf(LsFile("a", "a.txt", 5))).body!!)
        val r = e.core.handle(e.req("POST", "cancel", mapOf("sessionId" to res.sessionId)), ByteArrayInputStream(ByteArray(0)), "10.0.0.2")
        assertEquals(200, r.status)
        assertEquals(LsEnd.CANCELLED, e.finished.single().second)
        assertFalse(e.core.hasSession)
        assertEquals(403, e.upload(res.sessionId, "a", res.tokens.getValue("a"), "abcde".toByteArray()).status)
    }

    @Test fun unknownPathIs404() {
        val e = env()
        assertEquals(404, e.core.handle(e.req("GET", "nope"), ByteArrayInputStream(ByteArray(0)), "1.1.1.1").status)
        assertNotNull(e.core)
    }
}
