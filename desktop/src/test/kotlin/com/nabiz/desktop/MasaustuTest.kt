package com.nabiz.desktop

import com.nabiz.android.peer.PeerJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class MasaustuTest {
    @Test fun kesifIstegiVeYaniti() {
        val req = """{"t":"kesif","v":1}""".toByteArray()
        assertTrue(KesifCodec.isRequest(req, req.size))
        val bad = """{"t":"kesif","v":2}""".toByteArray()
        assertFalse(KesifCodec.isRequest(bad, bad.size))
        val m = PeerJson.parse(String(KesifCodec.reply("id1", "PC", 47821))) as Map<*, *>
        assertEquals("kesif.yanit", m["t"]); assertEquals("id1", m["id"]); assertEquals(47821L, (m["port"] as Number).toLong())
    }

    @Test fun linkVePanoKurallari() {
        assertTrue(PanoKurallari.linkUygun("https://example.com/a?b=1"))
        assertFalse(PanoKurallari.linkUygun("file:///etc/passwd"))
        assertFalse(PanoKurallari.linkUygun("javascript:alert(1)"))
        assertFalse(PanoKurallari.linkUygun("https://" + "a".repeat(5000)))
        assertTrue(PanoKurallari.isSensitive(listOf("application/x-java-serialized-object; class=ExcludeClipboardContentFromMonitorProcessing")))
        assertFalse(PanoKurallari.isSensitive(listOf("text/plain")))
        assertFalse(PanoKurallari.metinUygun(""))
    }

    @Test fun bicim() {
        assertEquals("512 B", Bicim.bayt(512))
        assertEquals("1,5 KB", Bicim.bayt(1536))
        assertEquals("2 sa 5 dk", Bicim.sure(2 * 3600 + 5 * 60))
    }

    @Test fun kimlikVePinKalici() {
        val dir = Files.createTempDirectory("nabiz-kimlik").toFile()
        val a = Kimlik(dir)
        val b = Kimlik(dir)
        assertTrue(a.publicKey.contentEquals(b.publicKey))
        assertEquals(a.cihazId, b.cihazId)
        assertEquals(null, a.pin())
        a.savePin(Pin(b.publicKey, "Tel"))
        assertEquals("Tel", Kimlik(dir).pin()?.ad)
        a.clearPin()
        assertEquals(null, a.pin())
        dir.deleteRecursively()
    }
}
