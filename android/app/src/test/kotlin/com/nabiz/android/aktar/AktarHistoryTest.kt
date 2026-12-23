package com.nabiz.android.aktar

import com.nabiz.android.peer.AktarFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class AktarHistoryTest {
    private fun t(aid: String, st: TransferStatus, ls: Boolean = false) = TransferInfo(
        aid, TransferDir.IN, "Mac", listOf(AktarFile(0, "a.jpg", 10, "image/jpeg", 1_700_000_000L)), st,
        doneBytes = 10, startedAt = 5, endedAt = 9, locations = listOf("content://media/x/1"), ls = ls, detail = null,
    )

    @Test fun roundTripKeepsFields() {
        val back = AktarHistoryCodec.decode(AktarHistoryCodec.encode(listOf(t("a", TransferStatus.DONE, true), t("b", TransferStatus.REJECTED))))
        assertEquals(2, back.size)
        assertEquals(t("a", TransferStatus.DONE, true), back[0])
        assertEquals(TransferStatus.REJECTED, back[1].status)
    }

    @Test fun unfinishedBecomeInterrupted() {
        val back = AktarHistoryCodec.decode(AktarHistoryCodec.encode(listOf(
            t("a", TransferStatus.ACTIVE), t("b", TransferStatus.OFFERED), t("c", TransferStatus.WAITING), t("d", TransferStatus.CONNECTING),
        )))
        assertTrue(back.all { it.status == TransferStatus.FAILED && it.detail == "Yarıda kaldı" && !it.running })
    }

    @Test fun capsAt50AndSurvivesGarbage() {
        val many = (1..80).map { t("x$it", TransferStatus.DONE) }
        assertEquals(50, AktarHistoryCodec.decode(AktarHistoryCodec.encode(many)).size)
        assertTrue(AktarHistoryCodec.decode("bozuk").isEmpty())
        assertTrue(AktarHistoryCodec.decode("""{"kayitlar":[1,{"aid":"x"}]}""").isEmpty())
    }

    @Test fun storeSavesAndLoads() {
        val f = Files.createTempDirectory("hist").resolve("g.json").toFile()
        val s = AktarHistoryStore(f)
        assertTrue(s.load().isEmpty())
        s.save(listOf(t("a", TransferStatus.DONE)))
        assertEquals("a", s.load().single().aid)
    }
}
