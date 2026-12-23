package com.nabiz.android.service

import com.nabiz.android.dil.tk
import com.nabiz.android.dil.t
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkReason
import com.nabiz.android.peer.LinkState
import com.nabiz.android.peer.PeerMessage

/**
 * Mac durum dugmeleri icin TEK kural tablosu (duzeltme spesifikasyonu C). Mac sekmesi ve canli bildirim karti bunu kullanir.
 * - Ekran acik + kilitsiz: Kilitle, Uyut
 * - Ekran acik + kilitli: Uyut
 * - Ekran kapali ya da uykuya gidiyor: Uyandir (yalniz)
 * - Bagli degil ve son durum uyku: "Mac uykuda" metni, dugme yok
 */
object MacDugmeKurali {
    const val BEKLEME_MS = 5_000L

    data class Sonuc(val eylemler: List<String>, val uykuMetni: Boolean = false)

    private val ETIKET = mapOf("kilitle" to tk("Kilitle"), "uyut" to tk("Uyut"), "uyandir" to tk("Uyandır"))

    fun etiket(eylem: String): String = ETIKET[eylem]?.let { t(it) } ?: eylem

    fun hesapla(bagli: Boolean, ms: PeerMessage.MacState?, sonDurumUyku: Boolean = false): Sonuc {
        if (!bagli) return Sonuc(emptyList(), uykuMetni = sonDurumUyku)
        return when {
            ms == null -> Sonuc(listOf("kilitle", "uyut"))
            ms.ekranKapali || ms.uykuyaGidiyor -> Sonuc(listOf("uyandir"))
            ms.kilitli -> Sonuc(listOf("uyut"))
            else -> Sonuc(listOf("kilitle", "uyut"))
        }
    }

    fun hesapla(state: LinkState): Sonuc =
        hesapla(state.phase == LinkPhase.READY, state.macState, state.reason == LinkReason.SLEEPING || state.macState?.uykuyaGidiyor == true)

    /**
     * Basilan eylem "bekliyor" mu: yanit (cmd.result / mac.state) gelmediyse ve 5 sn dolmadiysa evet.
     * `basildiAt` eylemin basildigi an, `yanitAt` ondan sonra gelen ilk yanitin ani (yoksa null).
     */
    fun bekliyor(basildiAt: Long, simdi: Long, yanitAt: Long?): Boolean =
        (yanitAt == null || yanitAt < basildiAt) && simdi - basildiAt < BEKLEME_MS
}
