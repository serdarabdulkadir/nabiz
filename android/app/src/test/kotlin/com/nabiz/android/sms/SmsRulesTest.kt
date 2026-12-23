package com.nabiz.android.sms

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsRulesTest {
    @Test fun validateLimits() {
        assertNull(SmsRules.validate("+905551112233", "a".repeat(1600)))
        assertEquals("metin", SmsRules.validate("+905551112233", "a".repeat(1601)))
        assertEquals("metin", SmsRules.validate("+905551112233", "  "))
        assertEquals("numara", SmsRules.validate("abc", "x"))
        assertEquals("numara", SmsRules.validate("", "x"))
        assertNull(SmsRules.validate("0555 111 22 33", "x"))
    }

    @Test fun snippetCap() {
        assertEquals(200, SmsRules.snippet("a".repeat(500)).length)
        assertEquals("kısa", SmsRules.snippet("kısa"))
        val s = "a".repeat(199) + "😀" + "b"
        assertEquals(199, SmsRules.snippet(s).length)
    }

    @Test fun partCounts() {
        assertEquals(1, SmsRules.partCount("a".repeat(160)))
        assertEquals(2, SmsRules.partCount("a".repeat(161)))
        assertEquals(2, SmsRules.partCount("a".repeat(306)))
        assertEquals(3, SmsRules.partCount("a".repeat(307)))
        assertEquals(1, SmsRules.partCount("ş".repeat(70)))
        assertEquals(2, SmsRules.partCount("ş".repeat(71)))
        assertEquals(2, SmsRules.partCount("ş".repeat(134)))
        assertEquals(3, SmsRules.partCount("ş".repeat(135)))
        // Uzatma karakteri (€) 2 septet: 80 adet = 160
        assertEquals(1, SmsRules.partCount("€".repeat(80)))
        assertEquals(2, SmsRules.partCount("€".repeat(81)))
        // Maksimum 1600 karakter en cok 11 GSM parca
        assertEquals(11, SmsRules.partCount("a".repeat(1600)))
        assertTrue(SmsRules.isGsm7("Merhaba!")); assertFalse(SmsRules.isGsm7("Işık"))
    }

    @Test fun kidParse() {
        assertEquals(SmsRules.Kid.Thread(12), SmsRules.parseKid("12"))
        assertEquals(SmsRules.Kid.Address("+90531"), SmsRules.parseKid("a:+90531"))
        assertNull(SmsRules.parseKid("abc")); assertNull(SmsRules.parseKid("a:")); assertNull(SmsRules.parseKid("-3"))
    }

    @Test fun durumMapping() {
        assertNull(SmsRules.durum(1)); assertEquals("gonderildi", SmsRules.durum(2))
        assertEquals("basarisiz", SmsRules.durum(5)); assertEquals("bekliyor", SmsRules.durum(4)); assertEquals("bekliyor", SmsRules.durum(6))
    }

    @Test fun pageClamp() {
        assertEquals(50, SmsRules.clampPage(null)); assertEquals(200, SmsRules.clampPage(9999)); assertEquals(1, SmsRules.clampPage(-5))
    }

    @Test fun trackerMultipart() {
        val t = SmsSendTracker()
        t.register("g1", 33, "+90", "uzun", 3)
        assertNull(t.onPart("g1", true)); assertNull(t.onPart("g1", true))
        val o = t.onPart("g1", true)!!
        assertTrue(o.ok); assertEquals(33L, o.reqId)
        assertNull(t.onPart("g1", true))
    }

    @Test fun trackerFailsFastOnce() {
        val t = SmsSendTracker()
        t.register("g2", null, "+90", "x", 2)
        assertNull(t.onPart("g2", true))
        val o = t.onPart("g2", false)!!
        assertFalse(o.ok)
        assertNull(t.onPart("g2", true)); assertNull(t.onPart("bilinmeyen", true))
    }
}
