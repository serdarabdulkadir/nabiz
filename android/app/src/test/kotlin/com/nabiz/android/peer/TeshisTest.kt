package com.nabiz.android.peer

import org.junit.Assert.assertEquals
import org.junit.Test

class TeshisTest {
    private fun g(
        phase: LinkPhase = LinkPhase.SEARCHING, via: LinkVia = LinkVia.LOCAL, reason: LinkReason = LinkReason.NOT_FOUND,
        pinli: Boolean = true, wifi: Boolean = true, ag: Boolean = true, uzak: Boolean = false, pil: Boolean = false,
    ) = Teshis.karar(TeshisGirdi(phase, via, reason, pinli, wifi, ag, uzak, pil))

    @Test fun bagliDurumlar() {
        assertEquals(TeshisSonuc(TeshisDurum.BAGLI_YEREL), g(LinkPhase.READY, reason = LinkReason.NONE, pil = true))
        assertEquals(TeshisSonuc(TeshisDurum.BAGLI_UZAK), g(LinkPhase.READY, LinkVia.RELAY))
        assertEquals(TeshisDurum.BAGLANIYOR, g(LinkPhase.CONNECTING).durum)
        assertEquals(TeshisDurum.BAGLANIYOR, g(reason = LinkReason.NONE).durum)
        assertEquals("Bağlı · Yerel · 4 ms", Teshis.metin(g(LinkPhase.READY), 4, ""))
    }

    @Test fun nedenVeCozum() {
        assertEquals(TeshisEylem.QR_BAGLA, g(pinli = false).eylem)
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.ANAHTAR_DEGISTI, TeshisEylem.QR_BAGLA), g(reason = LinkReason.KEY_CHANGED))
        assertEquals(TeshisEylem.GUNCELLE, g(reason = LinkReason.VERSION).eylem)
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.MAC_UYKUDA), g(reason = LinkReason.SLEEPING, wifi = false))
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.WIFI_KAPALI, TeshisEylem.WIFI_AC), g(wifi = false))
        assertEquals(TeshisNeden.WIFI_KAPALI, g(wifi = false, ag = false, uzak = true).neden)
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.AG_FARKLI_UZAK_KAPALI, TeshisEylem.UZAK_AC), g(reason = LinkReason.LOST))
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.PIL_KISITI, TeshisEylem.PIL_DUZELT), g(uzak = true, pil = true))
        assertEquals(TeshisSonuc(TeshisDurum.YOK, TeshisNeden.BULUNAMADI, TeshisEylem.YENIDEN_ARA), g(uzak = true))
        // Mobil veride uzak acik: Wi-Fi uyarisi yok, Mac bulunamadi.
        assertEquals(TeshisNeden.BULUNAMADI, g(wifi = false, ag = true, uzak = true).neden)
        assertEquals("Mac'i bağla", Teshis.eylemMetni(g(pinli = false)))
        assertEquals("Yeniden bağla (QR)", Teshis.eylemMetni(g(reason = LinkReason.KEY_CHANGED)))
    }
}
