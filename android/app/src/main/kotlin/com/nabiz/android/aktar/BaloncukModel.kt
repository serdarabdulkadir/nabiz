package com.nabiz.android.aktar

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.transformLatest
import kotlinx.coroutines.flow.update

/** Bulut odada izin bekleyen tarayici (baloncukta "Bu tarayiciya izin ver?"). */
data class WebIzinIstek(val cid: String, val ad: String, val glif: String)

/** Baloncukta gosterilen oge: gelen aktarim ya da tarayici izin istegi. */
sealed class BaloncukOge {
    abstract val anahtar: String
    data class Aktarim(val t: TransferInfo) : BaloncukOge() { override val anahtar get() = t.aid }
    data class WebIzin(val istek: WebIzinIstek) : BaloncukOge() { override val anahtar get() = "izin:" + istek.cid }
}

/** Baloncukta hangi ogelerin gorunecegi (saf, JVM testli). */
object BaloncukSecici {
    /** "Bitti · Ac" karti bu kadar sonra kapanir. */
    const val BITIS_MS = 4_000L
    const val MAKS = 3

    private fun gosterilir(t: TransferInfo, gizli: Set<String>, simdi: Long): Boolean {
        if (t.dir != TransferDir.IN || t.aid in gizli) return false
        return when (t.status) {
            TransferStatus.OFFERED, TransferStatus.CONNECTING, TransferStatus.ACTIVE -> true
            TransferStatus.DONE -> t.endedAt > 0 && simdi - t.endedAt < BITIS_MS
            else -> false
        }
    }

    /** Once eylem bekleyenler (teklif, izin), sonra suren, sonra biten; en cok `MAKS`. */
    fun sec(transfers: List<TransferInfo>, izinler: List<WebIzinIstek>, gizli: Set<String>, simdi: Long): List<BaloncukOge> {
        val beklenen = ArrayList<BaloncukOge>()
        izinler.forEach { if ("izin:" + it.cid !in gizli) beklenen += BaloncukOge.WebIzin(it) }
        val uygun = transfers.filter { gosterilir(it, gizli, simdi) }
        uygun.filter { it.status == TransferStatus.OFFERED }.forEach { beklenen += BaloncukOge.Aktarim(it) }
        val geri = uygun.filter { it.status != TransferStatus.OFFERED }
            .sortedBy { if (it.status == TransferStatus.DONE) 1 else 0 }
            .map { BaloncukOge.Aktarim(it) }
        return (beklenen + geri).take(MAKS)
    }

    /** En yakin "Bitti" kartinin kapanmasina kalan ms; yoksa null. */
    fun kalanMs(transfers: List<TransferInfo>, gizli: Set<String>, simdi: Long): Long? =
        transfers.filter { it.status == TransferStatus.DONE && gosterilir(it, gizli, simdi) }
            .minOfOrNull { it.endedAt + BITIS_MS - simdi }?.takeIf { it > 0 }
}

/** Baloncuk durumu: aktarim listesi + izin istekleri + gizlenenler -> gorunen ogeler (sure dolunca kendini yeniler). */
class BaloncukDenetleyici(
    transfers: Flow<List<TransferInfo>>,
    izinler: Flow<List<WebIzinIstek>>,
    private val simdi: () -> Long = { System.currentTimeMillis() },
) {
    private val _gizli = MutableStateFlow<Set<String>>(emptySet())
    val gizli: StateFlow<Set<String>> = _gizli.asStateFlow()

    /** Yukari kaydirilan kart gizlenir (kayit listede kalir). */
    fun gizle(anahtar: String) { _gizli.update { it + anahtar } }

    @OptIn(ExperimentalCoroutinesApi::class)
    val ogeler: Flow<List<BaloncukOge>> = combine(transfers, izinler, _gizli) { t, w, g -> Triple(t, w, g) }
        .transformLatest { (t, w, g) ->
            while (true) {
                emit(BaloncukSecici.sec(t, w, g, simdi()))
                delay(BaloncukSecici.kalanMs(t, g, simdi()) ?: break)
            }
        }
}
