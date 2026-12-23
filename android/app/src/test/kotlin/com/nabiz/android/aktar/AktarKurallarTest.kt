package com.nabiz.android.aktar

import com.nabiz.android.peer.AktarFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AktarKurallarTest {
    private fun t(aid: String, st: TransferStatus, dir: TransferDir = TransferDir.IN, ended: Long = 0, tur: String = "image/jpeg") = TransferInfo(
        aid, dir, "Mac", listOf(AktarFile(0, "a", 10, tur)), st, endedAt = ended,
    )

    @Test fun listeSonUcuGosterirAktifVeOnayBekleyenlerSayilmaz() {
        val l = listOf(
            t("o", TransferStatus.OFFERED), t("a", TransferStatus.ACTIVE),
            t("d1", TransferStatus.DONE), t("d2", TransferStatus.DONE), t("d3", TransferStatus.FAILED), t("d4", TransferStatus.DONE), t("d5", TransferStatus.REJECTED),
        )
        assertEquals(5, AktarListe.gecmisSayisi(l))
        assertEquals(listOf("o", "a", "d1", "d2", "d3"), AktarListe.gorunen(l, tumu = false).map { it.aid })
        assertEquals(l.map { it.aid }, AktarListe.gorunen(l, tumu = true).map { it.aid })
    }

    @Test fun temizleYalnizBitenleriSiler() {
        val l = listOf(t("o", TransferStatus.OFFERED), t("a", TransferStatus.ACTIVE), t("w", TransferStatus.WAITING), t("d", TransferStatus.DONE), t("f", TransferStatus.FAILED), t("c", TransferStatus.CANCELLED))
        assertEquals(listOf("o", "a", "w"), AktarListe.temizle(l).map { it.aid })
        assertTrue(AktarListe.temizle(emptyList()).isEmpty())
    }

    @Test fun temizlenenGecmisDosyadanDaSilinir() {
        val l = listOf(t("a", TransferStatus.DONE), t("b", TransferStatus.FAILED))
        val back = AktarHistoryCodec.decode(AktarHistoryCodec.encode(AktarListe.temizle(l)))
        assertTrue(back.isEmpty())
    }

    @Test fun otomatikKabulKararTablosu() {
        // Eslesmis Mac: yalniz kendi anahtari.
        assertTrue(AutoAccept.karar(AktarKaynak.ESLESMIS_MAC, macOto = true, yabanciOto = false))
        assertFalse(AutoAccept.karar(AktarKaynak.ESLESMIS_MAC, macOto = false, yabanciOto = true))
        // Izinli tarayici: hep sormadan.
        assertTrue(AutoAccept.karar(AktarKaynak.IZINLI_TARAYICI, macOto = false, yabanciOto = false))
        // LocalSend yabanci: varsayilan (kapali) onay ister; Mac anahtari etkilemez.
        assertFalse(AutoAccept.karar(AktarKaynak.LOCALSEND, macOto = true, yabanciOto = false))
        assertTrue(AutoAccept.karar(AktarKaynak.LOCALSEND, macOto = false, yabanciOto = true))
    }

    @Test fun ozetMetni() {
        val f = { tur: String -> AktarFile(0, "x", 1_048_576, tur) }
        assertEquals("2 fotoğraf · 2.0 MB", AktarText.ozet(listOf(f("image/png"), f("image/jpeg"))))
        assertEquals("1 video · 1.0 MB", AktarText.ozet(listOf(f("video/mp4"))))
        assertEquals("2 dosya · 2.0 MB", AktarText.ozet(listOf(f("image/png"), f("application/pdf"))))
    }

    @Test fun baloncukSecimi() {
        val simdi = 100_000L
        val l = listOf(
            t("done", TransferStatus.DONE, ended = simdi - 1_000), t("eski", TransferStatus.DONE, ended = simdi - 9_000),
            t("act", TransferStatus.ACTIVE), t("off", TransferStatus.OFFERED), t("giden", TransferStatus.ACTIVE, dir = TransferDir.OUT),
            t("red", TransferStatus.REJECTED),
        )
        val izin = listOf(WebIzinIstek("c1", "Chrome", "pc"))
        val s = BaloncukSecici.sec(l, izin, emptySet(), simdi)
        assertEquals(listOf("izin:c1", "off", "act"), s.map { it.anahtar })
        // Gizlenen (yukari kaydirilan) donmez; kalan en cok 3.
        assertEquals(listOf("izin:c1", "act", "done"), BaloncukSecici.sec(l, izin, setOf("off"), simdi).map { it.anahtar })
        // "Bitti" 4 sn sonra kapanir.
        assertEquals(3_000L, BaloncukSecici.kalanMs(l, emptySet(), simdi))
        assertNull(BaloncukSecici.kalanMs(l.filter { it.aid == "eski" }, emptySet(), simdi))
    }
}
