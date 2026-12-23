package com.nabiz.android.yedek

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class MemStore : SentStore {
    val sent = HashSet<String>()
    val tries = HashMap<String, Pair<String, Int>>()
    override fun isSent(sig: String) = sig in sent
    override fun markSent(sigs: Collection<String>) { sent += sigs; sigs.forEach { tries.remove(it) } }
    override fun attempts(sig: String) = tries[sig]?.second ?: 0
    override fun recordFailure(sig: String, name: String): Int { val n = attempts(sig) + 1; tries[sig] = name to n; return n }
    override fun skipped() = tries.filter { it.value.second >= BackupRules.MAX_ATTEMPTS }.map { SkippedItem(it.key, it.value.first, it.value.second) }
}

class BackupDedupeTest {
    private fun it(id: Long, album: String = "Camera", size: Long = 100, mod: Long = 5) = BackupItem(id, false, "f$id.jpg", id, size, mod, album)

    @Test fun albumClause() {
        assertEquals("" to emptyList<String>(), BackupRules.albumClause(null))
        assertEquals(" AND bucket_display_name IN (?,?)" to listOf("Camera", "Screenshots"), BackupRules.albumClause(BackupRules.DEFAULT_ALBUMS))
        assertEquals(" AND 0", BackupRules.albumClause(emptySet()).first)
        val (sel, args) = BackupRules.selection(BackupCursor(1, 2), false, setOf("Camera"))
        assertTrue(sel.endsWith("AND bucket_display_name IN (?)"))
        assertEquals(listOf("1", "1", "2", "Camera"), args.toList())
        assertEquals(arrayOf("Camera").toList(), BackupRules.totalSelection(true, setOf("Camera")).second.toList())
        assertEquals(0, BackupRules.totalSelection(true).second.size)
    }

    @Test fun albumFilterAndLabels() {
        assertTrue(BackupRules.inAlbums(it(1, "Camera"), BackupRules.DEFAULT_ALBUMS))
        assertFalse(BackupRules.inAlbums(it(1, "WhatsApp"), BackupRules.DEFAULT_ALBUMS))
        assertTrue(BackupRules.inAlbums(it(1, "WhatsApp"), null))
        assertEquals("Kamera, Ekran görüntüleri", BackupRules.albumSummary(BackupRules.DEFAULT_ALBUMS))
        assertEquals(listOf("Camera", "Screenshots", "Download", "WhatsApp"), BackupRules.albumChoices(listOf("WhatsApp", "Download", "Screenshots", "Camera"), setOf("Camera")))
    }

    @Test fun signatureSkipsAlreadySentEvenIfCursorRewinds() {
        val st = MemStore()
        val a = it(1); val b = it(2)
        assertEquals("1:100:5", BackupRules.signature(a))
        assertEquals(listOf(a, b), BackupRules.pending(listOf(a, b), st))
        BackupRules.record(st, listOf(a), true)
        // imlec sifirlandi: ayni liste tekrar gelir, a elenir
        assertEquals(listOf(b), BackupRules.pending(listOf(a, b), st))
        // dosya degisti (boyut/tarih) -> yeni imza, yeniden gonderilir
        assertEquals(listOf(it(1, size = 101)), BackupRules.pending(listOf(it(1, size = 101)), st))
        assertEquals(listOf(it(1, mod = 6)), BackupRules.pending(listOf(it(1, mod = 6)), st))
    }

    @Test fun attemptCounterSkipsAfterThree() {
        val st = MemStore()
        val bad = it(7); val ok = it(8)
        repeat(2) { BackupRules.record(st, listOf(bad), false) }
        assertEquals(2, st.attempts(BackupRules.signature(bad)))
        assertEquals(listOf(bad, ok), BackupRules.pending(listOf(bad, ok), st))
        assertNull(BackupRules.skippedLabel(st.skipped().size))
        BackupRules.record(st, listOf(bad), false)
        assertEquals(listOf(ok), BackupRules.pending(listOf(bad, ok), st))
        assertEquals("Atlanan 1", BackupRules.skippedLabel(st.skipped().size))
        assertEquals("f7.jpg", st.skipped().single().name)
        assertEquals("3/12", BackupRules.progressLabel(3, 12))
    }

    @Test fun successClearsAttempts() {
        val st = MemStore(); val a = it(3)
        BackupRules.record(st, listOf(a), false)
        BackupRules.record(st, listOf(a), true)
        assertEquals(0, st.attempts(BackupRules.signature(a)))
        assertTrue(BackupRules.pending(listOf(a), st).isEmpty())
    }
}
