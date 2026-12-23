package com.nabiz.android.aktar

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PaylasimKuraliTest {
    private fun k(s: String?, y: String?) = PaylasimKurali.kabul(s, y, "com.nabiz.android")

    @Test fun yalnizBaskaUygulamaninContentAdresi() {
        assertTrue(k("content", "media"))
        assertTrue(k("content", "0@media"))
        assertTrue(k("content", "com.nabiz.androidx.dosya"))
        assertFalse(k("file", ""))
        assertFalse(k(null, "media"))
        assertFalse(k("content", null))
    }

    @Test fun kendiSaglayicimizReddedilir() {
        assertFalse(k("content", "com.nabiz.android.pano"))
        assertFalse(k("content", "com.nabiz.android.onizleme"))
        assertFalse(k("content", "0@com.nabiz.android.pano"))
        assertFalse(k("CONTENT", "COM.nabiz.android.pano"))
    }
}
