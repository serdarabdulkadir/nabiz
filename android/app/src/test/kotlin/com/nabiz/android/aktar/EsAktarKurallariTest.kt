package com.nabiz.android.aktar

import com.nabiz.android.peer.EsId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class EsAktarKurallariTest {
    private class Is(override val es: EsId) : EsSahipli
    private val a = EsId("a")
    private val b = EsId("b")

    @Test fun baskaEstenAyniAidYokSayilir() {
        val runs = EsAktarlari<Is>()
        val r = Is(a)
        runs["x"] = r
        assertSame(r, runs.gelen(a, "x"))
        assertNull(runs.gelen(b, "x"))
        assertTrue(runs.containsKey("x"))      // baska esin ayni aid'li teklifi de acilmaz
        assertEquals(r, runs["x"])
    }

    @Test fun istekPenceresiYalnizIstenenEs() {
        val i = IstekPencereleri()
        assertFalse(i.gecerli(a, 1_000))
        i.yapildi(a, 1_000)
        assertTrue(i.gecerli(a, 2_000))
        assertFalse(i.gecerli(b, 2_000))
        assertFalse(i.gecerli(a, 1_000 + 61_000))
    }
}
