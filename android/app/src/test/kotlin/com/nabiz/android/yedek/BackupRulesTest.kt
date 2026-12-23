package com.nabiz.android.yedek

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BackupRulesTest {
    private fun it(id: Long, d: Long) = BackupItem(id, false, "f$id", d)

    @Test fun selectionUsesDateAddedThenId() {
        val (sel, args) = BackupRules.selection(BackupCursor(100, 7), true)
        assertTrue(sel.contains("media_type IN (1, 3)"))
        assertTrue(sel.contains("date_added > ? OR (date_added = ? AND _id > ?)"))
        assertEquals(listOf("100", "100", "7"), args.toList())
        assertTrue(BackupRules.selection(BackupCursor.ZERO, false).first.contains("media_type IN (1)"))
    }

    @Test fun isAfterOrdering() {
        val c = BackupCursor(100, 7)
        assertTrue(BackupRules.isAfter(it(8, 100), c))
        assertFalse(BackupRules.isAfter(it(7, 100), c))
        assertFalse(BackupRules.isAfter(it(99, 99), c))
        assertTrue(BackupRules.isAfter(it(1, 101), c))
    }

    @Test fun batchesOf50() {
        val items = (1L..120L).map { it(it, it) }
        val b = BackupRules.batches(items)
        assertEquals(listOf(50, 50, 20), b.map { it.size })
        assertTrue(BackupRules.batches(emptyList()).isEmpty())
        assertEquals(1, BackupRules.batches(items.take(50)).size)
    }

    @Test fun advanceMovesToLastAndNeverBack() {
        val c = BackupRules.advance(BackupCursor.ZERO, listOf(it(1, 10), it(2, 10), it(3, 11)))
        assertEquals(BackupCursor(11, 3), c)
        assertEquals(c, BackupRules.advance(c, listOf(it(1, 5))))
        assertEquals(c, BackupRules.advance(c, emptyList()))
    }

    @Test fun initialCursor() {
        assertEquals(BackupCursor.ZERO, BackupRules.initialCursor(true, BackupCursor(5, 5)))
        assertEquals(BackupCursor(5, 5), BackupRules.initialCursor(false, BackupCursor(5, 5)))
        assertEquals(BackupCursor.ZERO, BackupRules.initialCursor(false, null))
    }

    @Test fun statusLine() {
        assertEquals("Son yedek · 5 dk önce · 12 bekliyor", BackupRules.statusLine(12, 1000, 1300))
        assertEquals("Son yedek · henüz yok · 0 bekliyor", BackupRules.statusLine(0, null, 1300))
        assertEquals("az önce", BackupRules.relative(10))
        assertEquals("2 sa önce", BackupRules.relative(7200))
        assertEquals("3 gün önce", BackupRules.relative(3 * 86400L))
    }
}

class BackupWidenTest {
    private val cam = setOf("Camera")
    private val camShot = setOf("Camera", "Screenshots")

    @Test fun yeniAlbumEklenincGenisler() {
        assertTrue(BackupRules.selectionWidened(false, cam, false, camShot))
        assertTrue(BackupRules.selectionWidened(false, cam, true, cam))
    }

    @Test fun daralmaYaDaAyniSecimGenislemez() {
        assertFalse(BackupRules.selectionWidened(false, camShot, false, cam))
        assertFalse(BackupRules.selectionWidened(false, cam, false, cam))
        assertFalse(BackupRules.selectionWidened(true, cam, false, cam))
        assertFalse(BackupRules.selectionWidened(true, cam, true, camShot))
    }
}
