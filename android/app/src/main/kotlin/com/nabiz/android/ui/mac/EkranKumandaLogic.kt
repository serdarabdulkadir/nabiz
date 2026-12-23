package com.nabiz.android.ui.mac

import com.nabiz.android.peer.KumandaMutlak

// Duzeltme spesifikasyonu A: Mac ekrani goruntusu uzerinde dokunmatik kumanda. Compose'dan ayri, JVM testli.

/** Goruntunun kutu icinde gercekte cizildigi alan (piksel). */
data class GoruntuAlani(val sol: Float, val ust: Float, val en: Float, val boy: Float) {
    companion object {
        /** Oran korunarak sigdirma (ContentScale.Fit): letterbox paylari esit iki yana dagilir. */
        fun sigdir(kutuEn: Float, kutuBoy: Float, resimEn: Float, resimBoy: Float): GoruntuAlani {
            if (kutuEn <= 0f || kutuBoy <= 0f || resimEn <= 0f || resimBoy <= 0f) return GoruntuAlani(0f, 0f, 0f, 0f)
            val o = minOf(kutuEn / resimEn, kutuBoy / resimBoy)
            val w = resimEn * o; val h = resimBoy * o
            return GoruntuAlani((kutuEn - w) / 2f, (kutuBoy - h) / 2f, w, h)
        }
    }

    /**
     * Kutu icindeki dokunus noktasini (px) Mac ekranina gore 0-1'e cevirir. Yakinlastirma (`olcek`, kutu merkezi etrafinda)
     * ve kaydirma (`kaymaX/Y`) geri alinir; letterbox payina dusen nokta null.
     */
    fun normalize(px: Float, py: Float, kutuEn: Float, kutuBoy: Float, olcek: Float = 1f, kaymaX: Float = 0f, kaymaY: Float = 0f): Pair<Double, Double>? {
        if (en <= 0f || boy <= 0f) return null
        val cx = kutuEn / 2f; val cy = kutuBoy / 2f
        val ux = (px - cx - kaymaX) / olcek + cx
        val uy = (py - cy - kaymaY) / olcek + cy
        val x = (ux - sol) / en; val y = (uy - ust) / boy
        if (x < 0f || x > 1f || y < 0f || y > 1f) return null
        return x.toDouble() to y.toDouble()
    }
}

/** Surukleme konumlarini birlestirir: en cok `hz`/sn `kumanda.mutlak` (son konum gecerli). */
class KonumBirlestirici(hz: Int = 60) {
    private val aralikMs: Long = (1000L + hz - 1) / hz
    private var bekleyen: Pair<Double, Double>? = null
    private var son = Long.MIN_VALUE / 2

    fun tasi(x: Double, y: Double) { bekleyen = x to y }

    fun bosalt(simdiMs: Long, basili: Boolean): KumandaMutlak? {
        val p = bekleyen ?: return null
        if (simdiMs - son < aralikMs) return null
        son = simdiMs; bekleyen = null
        return KumandaMutlak(p.first, p.second, basili = basili)
    }

    /** Birakmadan once kalan konum (zaman sinirina bakmadan). */
    fun kalan(basili: Boolean): KumandaMutlak? = bekleyen?.let { bekleyen = null; KumandaMutlak(it.first, it.second, basili = basili) }
}

/** Mutlak kumanda jestleri -> mesaj. */
object MutlakEsleme {
    fun dokun(x: Double, y: Double) = KumandaMutlak(x, y, tik = "sol")
    fun ciftDokun(x: Double, y: Double) = KumandaMutlak(x, y, tik = "cift")
    fun uzunBas(x: Double, y: Double) = KumandaMutlak(x, y, tik = "sag")
    fun surukleBasla(x: Double, y: Double) = KumandaMutlak(x, y, basili = true)
    fun surukleBitir(x: Double, y: Double) = KumandaMutlak(x, y, basili = false)
}
