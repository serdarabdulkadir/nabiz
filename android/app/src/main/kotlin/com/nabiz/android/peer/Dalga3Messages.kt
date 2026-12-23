package com.nabiz.android.peer

// docs/protokol.md bolum 22: kamera (22.1), belge tarama (22.2), kumanda (22.3). Alan adlari Mac tarafiyla ayni.

/** Odak noktasi: goruntu icinde 0-1 araliginda. */
data class KameraOdak(val x: Double, val y: Double)

sealed class Dalga3Message : PeerMessage()

// --- 22.1 Kamera ---
/** mac->tel. `lens`: arka / on; `boy`: 720 / 1080; `fps`: 30 / 60. */
data class KameraAc(val lens: String, val boy: Int, val fps: Int, override val id: Long? = null) : Dalga3Message()
/** tel->mac. `hata`: izin_yok / mesgul / desteklenmiyor. */
data class KameraDurum(
    val acik: Boolean, val lens: String? = null, val boy: Int? = null, val fps: Int? = null,
    val hata: String? = null, val port: Int? = null, override val id: Long? = null,
) : Dalga3Message()
/** mac->tel. Yalniz verilen alanlar degisir. */
data class KameraAyar(
    val lens: String? = null, val zoom: Double? = null, val fener: Boolean? = null, val odak: KameraOdak? = null,
    override val id: Long? = null,
) : Dalga3Message()
/** iki yon. */
data class KameraKapat(override val id: Long? = null) : Dalga3Message()
/** mac->tel: tam cozunurluk foto, Aktar `oto:"istek"` ile gelir. */
data class KameraFoto(val istekId: String, override val id: Long? = null) : Dalga3Message()

// --- 22.2 Tarama ---
data class TaraIste(override val id: Long? = null) : Dalga3Message()

// --- 22.3 Kumanda --- (klavye metni gunluge yazilmaz)
data class KumandaFare(val dx: Double, val dy: Double, override val id: Long? = null) : Dalga3Message()
/** `tus`: sol / sag / orta. `basili`: surukleme (true = bas, false = birak). */
data class KumandaTik(val tus: String, val cift: Boolean? = null, val basili: Boolean? = null, override val id: Long? = null) : Dalga3Message()
data class KumandaKaydir(val dx: Double, val dy: Double, override val id: Long? = null) : Dalga3Message()
/** `metin` ya da `tus` (enter/esc/sil/tab/sol/sag/yukari/asagi/bosluk); `ek`: cmd/opt/ctrl/shift. */
data class KumandaKlavye(val metin: String? = null, val tus: String? = null, val ek: List<String>? = null, override val id: Long? = null) : Dalga3Message() {
    override fun toString() = "KumandaKlavye(tus=$tus, ek=$ek)"
}
/** Ekran goruntusu uzerinden mutlak konum (0-1, Mac ana ekranina gore). `tik`: sol / sag / cift / null (yalniz tasi); `basili`: surukleme. */
data class KumandaMutlak(val x: Double, val y: Double, val tik: String? = null, val basili: Boolean? = null, override val id: Long? = null) : Dalga3Message()
/** mac->tel: Erisilebilirlik izni verilmis mi. */
data class KumandaDurum(val izin: Boolean, override val id: Long? = null) : Dalga3Message()

internal object Dalga3Codec {
    private fun Fields.dbl(k: String): Double = doubleOpt(k) ?: throw PeerProtocolException("eksik alan: $k")
    private fun Fields.boolNull(k: String): Boolean? = m[k] as? Boolean

    fun write(m: Dalga3Message, out: MutableMap<String, Any?>) {
        fun put(k: String, v: Any?) { if (v != null) out[k] = v }
        when (m) {
            is KameraAc -> { out["t"] = "kamera.ac"; out["lens"] = m.lens; out["boy"] = m.boy; out["fps"] = m.fps }
            is KameraDurum -> {
                out["t"] = "kamera.durum"; out["acik"] = m.acik
                put("lens", m.lens); put("boy", m.boy); put("fps", m.fps); put("hata", m.hata); put("port", m.port)
            }
            is KameraAyar -> {
                out["t"] = "kamera.ayar"; put("lens", m.lens); put("zoom", m.zoom); put("fener", m.fener)
                m.odak?.let { out["odak"] = mapOf("x" to it.x, "y" to it.y) }
            }
            is KameraKapat -> out["t"] = "kamera.kapat"
            is KameraFoto -> { out["t"] = "kamera.foto"; out["istekId"] = m.istekId }
            is TaraIste -> out["t"] = "tara.iste"
            is KumandaFare -> { out["t"] = "kumanda.fare"; out["dx"] = m.dx; out["dy"] = m.dy }
            is KumandaTik -> { out["t"] = "kumanda.tik"; out["tus"] = m.tus; put("cift", m.cift); put("basili", m.basili) }
            is KumandaKaydir -> { out["t"] = "kumanda.kaydir"; out["dx"] = m.dx; out["dy"] = m.dy }
            is KumandaKlavye -> { out["t"] = "kumanda.klavye"; put("metin", m.metin); put("tus", m.tus); put("ek", m.ek) }
            is KumandaMutlak -> { out["t"] = "kumanda.mutlak"; out["x"] = m.x; out["y"] = m.y; put("tik", m.tik); put("basili", m.basili) }
            is KumandaDurum -> { out["t"] = "kumanda.durum"; out["izin"] = m.izin }
        }
    }

    /** Bolum 22 tipi degilse null. */
    fun decode(t: String, o: Fields, id: Long?): PeerMessage? = when (t) {
        "kamera.ac" -> KameraAc(o.str("lens"), o.int("boy"), o.int("fps"), id)
        "kamera.durum" -> KameraDurum(o.bool("acik"), o.strOpt("lens"), o.intOpt("boy"), o.intOpt("fps"), o.strOpt("hata"), o.intOpt("port"), id)
        "kamera.ayar" -> KameraAyar(
            o.strOpt("lens"), o.doubleOpt("zoom"), o.boolNull("fener"),
            o.mapOpt("odak")?.let { Fields(it) }?.let { KameraOdak(it.dbl("x"), it.dbl("y")) }, id,
        )
        "kamera.kapat" -> KameraKapat(id)
        "kamera.foto" -> KameraFoto(o.str("istekId"), id)
        "tara.iste" -> TaraIste(id)
        "kumanda.fare" -> KumandaFare(o.dbl("dx"), o.dbl("dy"), id)
        "kumanda.tik" -> KumandaTik(o.str("tus"), o.boolNull("cift"), o.boolNull("basili"), id)
        "kumanda.kaydir" -> KumandaKaydir(o.dbl("dx"), o.dbl("dy"), id)
        "kumanda.klavye" -> KumandaKlavye(o.strOpt("metin"), o.strOpt("tus"), o.listOpt("ek")?.mapNotNull { it as? String }, id)
        "kumanda.mutlak" -> KumandaMutlak(o.dbl("x"), o.dbl("y"), o.strOpt("tik"), o.boolNull("basili"), id)
        "kumanda.durum" -> KumandaDurum(o.bool("izin"), id)
        else -> null
    }
}
