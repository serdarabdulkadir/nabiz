package com.nabiz.android.aktar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AktarOriginalTest {
    @Test fun uriSiniflandirma() {
        assertEquals(UriKind.MEDIA, OriginalRules.kind("media"))
        assertEquals(UriKind.OTHER, OriginalRules.kind("com.miui.gallery.open"))
        assertEquals(UriKind.OTHER, OriginalRules.kind("com.nabiz.android.fileprovider"))
        assertEquals(UriKind.OTHER, OriginalRules.kind(null))
    }

    @Test fun silinmisKopyaSezgisi() {
        assertTrue(OriginalRules.looksStripped("1795717859318.jpg", hasExif = false))
        assertTrue(OriginalRules.looksStripped("1795717859318", hasExif = false))
        assertFalse(OriginalRules.looksStripped("1795717859318.jpg", hasExif = true))
        assertFalse(OriginalRules.looksStripped("IMG_20261120_101010.jpg", hasExif = false))
        assertFalse(OriginalRules.looksStripped("2026-11-20.jpg", hasExif = false))
        assertFalse(OriginalRules.looksStripped(".jpg", hasExif = false))
        assertFalse(OriginalRules.looksStripped(null, hasExif = false))
        assertFalse(OriginalRules.looksStripped("  ", hasExif = false))
    }

    @Test fun kesinYolYalnizGercekDosyaYolu() {
        assertEquals("/storage/emulated/0/DCIM/Camera/IMG_1.jpg", OriginalRules.realPath("/raw//storage/emulated/0/DCIM/Camera/IMG_1.jpg"))
        assertEquals("/sdcard/DCIM/a.jpg", OriginalRules.realPath("/external/sdcard/DCIM/a.jpg"))
        assertNull(OriginalRules.realPath("/images/media/123"))
        assertNull(OriginalRules.realPath("/storage/emulated/0/Android/data/com.miui.gallery/cache/x.jpg"))
        assertNull(OriginalRules.realPath("/storage/emulated/0/DCIM/../x.jpg"))
        assertNull(OriginalRules.realPath(null))
    }

    @Test fun tarihNormalizasyonu() {
        assertEquals(1_795_717_859L, AktarTime.toEpochSec(1_795_717_859_318L))
        assertEquals(1_795_717_859L, AktarTime.toEpochSec(1_795_717_859L))
        // Cekim tarihi (ms) once; yoksa / 0 ise date_modified (sn ya da ms).
        assertEquals(1_795_717_859L, AktarTime.pick(1_795_717_859_318L, 1_000L))
        assertEquals(1_000L, AktarTime.pick(0L, 1_000L))
        assertEquals(1_795_717_859L, AktarTime.pick(null, 1_795_717_859_000L))
        assertNull(AktarTime.pick(null, null))
        assertNull(AktarTime.pick(0L, 0L))
    }

    @Test fun secicIzinleriSurumeGore() {
        assertTrue("android.permission.READ_MEDIA_IMAGES" in MediaRules.permissions(34))
        assertTrue("android.permission.READ_EXTERNAL_STORAGE" in MediaRules.permissions(32))
        assertFalse("android.permission.ACCESS_MEDIA_LOCATION" in MediaRules.permissions(28))
        assertTrue("android.permission.ACCESS_MEDIA_LOCATION" in MediaRules.permissions(29))
        assertEquals(1_700_000_000_000L, MediaRules.sortKeyMs(0, 1_700_000_000L))
        assertEquals(5L, MediaRules.sortKeyMs(5, 1_700_000_000L))
    }
}
