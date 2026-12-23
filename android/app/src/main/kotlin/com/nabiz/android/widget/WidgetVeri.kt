package com.nabiz.android.widget

import com.nabiz.android.dil.Ceviri
import android.content.Context
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkState

/** Bolum 23.5: widget'in gosterdigi Mac durumu (saf; okunamayan deger null = "--"). */
data class WidgetVeri(
    val bagli: Boolean = false,
    val ad: String? = null,
    val pil: Int? = null,
    val sarj: Boolean = false,
    val cpu: Int? = null,
    val ram: Int? = null,
) {
    companion object {
        fun from(st: LinkState): WidgetVeri {
            val ready = st.phase == LinkPhase.READY
            val s = st.macSnap.takeIf { ready }
            val mem = s?.mem?.takeIf { it.total > 0 }
            return WidgetVeri(
                bagli = ready, ad = st.macName,
                pil = s?.battery?.level?.takeIf { it in 0..100 }, sarj = s?.battery?.charging == true,
                cpu = s?.cpu?.total?.coerceIn(0, 100),
                ram = mem?.let { ((it.used * 100) / it.total).toInt().coerceIn(0, 100) },
            )
        }

        fun yuzde(v: Int?): String = v?.let { Ceviri.yuzde(it) } ?: "--"
    }
}

/** Widget en cok dakikada bir yenilenir (pil dostu): son yenilemeden bu yana beklenecek sure. */
class WidgetKisitlayici(private val aralikMs: Long = ARALIK_MS) {
    private var son = Long.MIN_VALUE / 2

    fun bekleme(nowMs: Long): Long = (son + aralikMs - nowMs).coerceAtLeast(0L)
    fun yenilendi(nowMs: Long) { son = nowMs }

    companion object { const val ARALIK_MS = 60_000L }
}

/** Son durum SharedPreferences'ta: surec olse de widget son bilineni gosterir (yalniz sayilar, hassas veri yok). */
object WidgetDepo {
    private const val PREFS = "nabiz_widget"
    private fun p(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun yaz(ctx: Context, v: WidgetVeri) {
        p(ctx).edit().putBoolean("bagli", v.bagli).putString("ad", v.ad)
            .putInt("pil", v.pil ?: -1).putBoolean("sarj", v.sarj).putInt("cpu", v.cpu ?: -1).putInt("ram", v.ram ?: -1).apply()
    }

    fun oku(ctx: Context): WidgetVeri {
        val x = p(ctx)
        fun n(k: String) = x.getInt(k, -1).takeIf { it >= 0 }
        return WidgetVeri(x.getBoolean("bagli", false), x.getString("ad", null), n("pil"), x.getBoolean("sarj", false), n("cpu"), n("ram"))
    }
}
