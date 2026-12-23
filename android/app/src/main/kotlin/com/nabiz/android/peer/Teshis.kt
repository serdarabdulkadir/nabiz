package com.nabiz.android.peer

import com.nabiz.android.dil.t

// docs/protokol.md bolum 24.4: tek satirlik baglanti teshisi (mesaj yok). Saf karar fonksiyonu, JVM testli.

enum class TeshisDurum { BAGLI_YEREL, BAGLI_UZAK, BAGLANIYOR, YOK }

enum class TeshisNeden { YOK, ESLESME_YOK, MAC_UYKUDA, AG_FARKLI_UZAK_KAPALI, WIFI_KAPALI, PIL_KISITI, ANAHTAR_DEGISTI, SURUM, BULUNAMADI }

/** Tek dokunus cozum. */
enum class TeshisEylem { YOK, QR_BAGLA, UZAK_AC, WIFI_AC, PIL_DUZELT, GUNCELLE, YENIDEN_ARA }

data class TeshisGirdi(
    val phase: LinkPhase,
    val via: LinkVia,
    val reason: LinkReason,
    val pinli: Boolean,
    val wifi: Boolean,
    val ag: Boolean,
    val uzakAcik: Boolean,
    val pilKisitli: Boolean,
)

data class TeshisSonuc(val durum: TeshisDurum, val neden: TeshisNeden = TeshisNeden.YOK, val eylem: TeshisEylem = TeshisEylem.YOK)

object Teshis {
    fun karar(g: TeshisGirdi): TeshisSonuc {
        if (g.phase == LinkPhase.READY) {
            return TeshisSonuc(if (g.via == LinkVia.LOCAL) TeshisDurum.BAGLI_YEREL else TeshisDurum.BAGLI_UZAK)
        }
        if (g.phase == LinkPhase.CONNECTING || g.phase == LinkPhase.AWAIT_SAS) return TeshisSonuc(TeshisDurum.BAGLANIYOR)
        if (!g.pinli) return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.ESLESME_YOK, TeshisEylem.QR_BAGLA)
        when (g.reason) {
            LinkReason.KEY_CHANGED -> return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.ANAHTAR_DEGISTI, TeshisEylem.QR_BAGLA)
            LinkReason.VERSION, LinkReason.MAC_ESKI -> return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.SURUM, TeshisEylem.GUNCELLE)
            LinkReason.SLEEPING -> return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.MAC_UYKUDA)
            else -> {}
        }
        // Ilk arama turu (henuz neden yok): yalniz "baglaniyor".
        if (g.reason == LinkReason.NONE) return TeshisSonuc(TeshisDurum.BAGLANIYOR)
        if (!g.wifi && !g.uzakAcik) return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.WIFI_KAPALI, TeshisEylem.WIFI_AC)
        if (!g.wifi && !g.ag) return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.WIFI_KAPALI, TeshisEylem.WIFI_AC)
        if (g.wifi && !g.uzakAcik) return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.AG_FARKLI_UZAK_KAPALI, TeshisEylem.UZAK_AC)
        if (g.pilKisitli) return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.PIL_KISITI, TeshisEylem.PIL_DUZELT)
        return TeshisSonuc(TeshisDurum.YOK, TeshisNeden.BULUNAMADI, TeshisEylem.YENIDEN_ARA)
    }

    /** Durum satiri; `uyku` Mac uykudaysa "son gorulme" metni (MacCardModel.sleepingText). */
    fun metin(s: TeshisSonuc, rttMs: Int?, uyku: String): String = when (s.durum) {
        TeshisDurum.BAGLI_YEREL -> t("Bağlı · Yerel") + (rttMs?.let { " · $it ms" } ?: "")
        TeshisDurum.BAGLI_UZAK -> t("Bağlı · Uzak") + (rttMs?.let { " · $it ms" } ?: "")
        TeshisDurum.BAGLANIYOR -> t("Bağlanıyor…")
        TeshisDurum.YOK -> t("Bağlantı yok · ") + when (s.neden) {
            TeshisNeden.ESLESME_YOK -> t("Mac eşleşmedi")
            TeshisNeden.MAC_UYKUDA -> uyku
            TeshisNeden.AG_FARKLI_UZAK_KAPALI -> t("Mac aynı ağda değil, uzaktan erişim kapalı")
            TeshisNeden.WIFI_KAPALI -> t("Wi‑Fi kapalı")
            TeshisNeden.PIL_KISITI -> t("Pil kısıtlaması bağlantıyı kesiyor olabilir")
            TeshisNeden.ANAHTAR_DEGISTI -> t("Eşleşme anahtarı değişti")
            TeshisNeden.SURUM -> t("Sürüm uyumsuz")
            TeshisNeden.BULUNAMADI, TeshisNeden.YOK -> t("Mac bulunamadı")
        }
    }

    fun eylemMetni(s: TeshisSonuc): String? = when (s.eylem) {
        TeshisEylem.YOK -> null
        TeshisEylem.QR_BAGLA -> if (s.neden == TeshisNeden.ESLESME_YOK) t("Mac'i bağla") else t("Yeniden bağla (QR)")
        TeshisEylem.UZAK_AC -> t("Uzaktan erişimi aç")
        TeshisEylem.WIFI_AC -> t("Wi‑Fi'ı aç")
        TeshisEylem.PIL_DUZELT -> t("Düzelt")
        TeshisEylem.GUNCELLE -> t("Güncelle")
        TeshisEylem.YENIDEN_ARA -> t("Yeniden ara")
    }
}
