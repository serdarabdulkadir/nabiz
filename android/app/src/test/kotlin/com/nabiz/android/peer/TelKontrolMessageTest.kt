package com.nabiz.android.peer

import com.nabiz.android.phone.TelKontrolRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Bolum 21 (telefon kontrolu) ve stats sensor ornekleri: docs/fixtures/messages.json (Mac ile ortak). */
class TelKontrolMessageTest {
    private fun ornekler(): Map<String, Map<*, *>> {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (dir != null) {
            val f = File(dir, "docs/fixtures/messages.json")
            if (f.isFile) {
                val items = (PeerJson.parse(f.readText()) as Map<*, *>)["ornekler"] as List<*>
                return items.associate { (it as Map<*, *>)["ad"] as String to it["json"] as Map<*, *> }
            }
            dir = dir.parentFile
        }
        throw AssertionError("messages.json bulunamadi")
    }

    private fun dec(ad: String) = PeerCodec.decode(PeerJson.write(ornekler().getValue(ad)))

    @Test fun telCmdVeSonuc() {
        assertEquals(TelCmd("kilitle", 40), dec("tel-cmd-kilitle"))
        assertEquals(TelCmd("sessiz"), dec("tel-cmd-sessiz"))
        assertEquals(TelCmdResult("kilitle", "tamam", 40), dec("tel-cmd-result-tamam"))
        assertEquals(TelCmdResult("kilitle", "izin_yok", 41), dec("tel-cmd-result-izin-yok"))
    }

    @Test fun telStateKodlaCoz() {
        val s = dec("tel-state") as TelState
        assertEquals(TelState(kilitli = true, ekranAcik = false, zilModu = "titresim"), s)
        val back = PeerJson.parse(PeerCodec.encode(s)) as Map<*, *>
        assertEquals("tel.state", back["t"]); assertEquals(true, back["kilitli"]); assertEquals("titresim", back["zilModu"])
    }

    @Test fun zilModuEslemesi() {
        // AudioManager: SILENT=0, VIBRATE=1, NORMAL=2
        assertEquals("sessiz", TelKontrolRules.zilModuAdi(0))
        assertEquals("titresim", TelKontrolRules.zilModuAdi(1))
        assertEquals("sesli", TelKontrolRules.zilModuAdi(2))
        assertEquals(0, TelKontrolRules.ringerModu("sessiz"))
        assertEquals(1, TelKontrolRules.ringerModu("titresim"))
        assertEquals(2, TelKontrolRules.ringerModu("sesli"))
        assertNull(TelKontrolRules.ringerModu("kilitle"))
    }

    @Test fun izinYokDallari() {
        assertEquals("izin_yok", TelKontrolRules.kilitIzniSonucu(anahtarAcik = false, yoneticiEtkin = true))
        assertEquals("izin_yok", TelKontrolRules.kilitIzniSonucu(anahtarAcik = true, yoneticiEtkin = false))
        assertNull(TelKontrolRules.kilitIzniSonucu(anahtarAcik = true, yoneticiEtkin = true))
        assertEquals("izin_yok", TelKontrolRules.zilIzniSonucu("sessiz", politikaErisimi = false))
        assertNull(TelKontrolRules.zilIzniSonucu("sessiz", politikaErisimi = true))
        assertNull(TelKontrolRules.zilIzniSonucu("titresim", politikaErisimi = false))
        assertNull(TelKontrolRules.zilIzniSonucu("sesli", politikaErisimi = false))
    }

    @Test fun statsSensorluVeSensorsuz() {
        val a = dec("stats-mac-sensor") as PeerMessage.Stats
        assertEquals(71.5, a.snap.sensor!!.sicaklik!!, 0.0)
        assertEquals(listOf(2100), a.snap.sensor!!.fanRpm)
        assertEquals(8.4, a.snap.sensor!!.gucW!!, 0.0)
        val b = dec("stats-mac-sensorsuz") as PeerMessage.Stats
        assertNull(b.snap.sensor)
        assertTrue(PeerCodec.encode(b).contains("sensor").not())
    }
}
