package com.nabiz.android.peer

// docs/protokol.md bolum 23: Mac telefonda (Mac bildirimleri, Mac dosyalari, Mac ekrani, konum). Alan adlari Mac tarafiyla ayni.

sealed class Dalga3bMessage : PeerMessage()

// --- 23.1 --- (icerik gunluge yazilmaz)
/** mac->tel. `zaman` epoch sn. Ayni `anahtar` ikinci kez gelirse bildirim guncellenir. */
data class MacNotif(
    val anahtar: String, val uygulama: String, val paket: String,
    val baslik: String? = null, val alt: String? = null, val metin: String? = null, val zaman: Long,
    override val id: Long? = null,
) : Dalga3bMessage() { override fun toString() = "MacNotif(paket=$paket)" }

// --- 23.2 --- (alanlar bolum 19.1 ile ayni)
data class MacDosyaListe(val yol: String, val ofset: Int? = null, val adet: Int? = null, override val id: Long? = null) : Dalga3bMessage()
data class MacDosyaSayfa(
    val yol: String, val ofset: Int, val toplam: Int, val son: Boolean, val ogeler: List<DosyaOge>, override val id: Long? = null,
) : Dalga3bMessage()
data class MacDosyaIste(val yollar: List<String>, override val id: Long? = null) : Dalga3bMessage()
/** Istek yalniz `yol`; yanit `jpeg?` (base64, en cok 32 KiB). */
data class MacDosyaKucuk(val yol: String, val jpeg: String? = null, override val id: Long? = null) : Dalga3bMessage() {
    override fun toString() = "MacDosyaKucuk(yol=$yol)"
}

/** tel->mac: tam boy onizleme istegi; `en` uzun kenar (varsayilan 2048). */
data class MacDosyaOnizle(val yol: String, val en: Int? = null, override val id: Long? = null) : Dalga3bMessage()
/** mac->tel: onizleme JPEG'i (base64), `tur` MIME, `sayfa` PDF sayfa sayisi. */
data class MacDosyaOnizleme(
    val yol: String, val jpeg: String, val w: Int, val h: Int, val tur: String? = null, val sayfa: Int? = null, override val id: Long? = null,
) : Dalga3bMessage() { override fun toString() = "MacDosyaOnizleme(${w}x$h)" }
// --- 23.3 ---
/** tel->mac. `en` 320-3840 (varsayilan 1280), `kalite` 0-1 (0.7). */
data class EkranIste(val en: Int? = null, val kalite: Double? = null, override val id: Long? = null) : Dalga3bMessage()
data class EkranGoruntu(val jpeg: String, val w: Int, val h: Int, val zaman: Long, override val id: Long? = null) : Dalga3bMessage() {
    override fun toString() = "EkranGoruntu(${w}x$h)"
}

// --- 23.4 --- (konum gunluge yazilmaz)
data class KonumIste(override val id: Long? = null) : Dalga3bMessage()
data class Konum(
    val lat: Double, val lon: Double, val dogruluk: Double, val zaman: Long, val pil: Int? = null, override val id: Long? = null,
) : Dalga3bMessage() { override fun toString() = "Konum" }

internal object Dalga3bCodec {
    private fun Fields.dbl(k: String): Double = doubleOpt(k) ?: throw PeerProtocolException("eksik alan: $k")

    private fun ogeMap(o: DosyaOge): Map<String, Any?> {
        val x = hashMapOf<String, Any?>("ad" to o.ad, "klasor" to o.klasor, "degisme" to o.degisme)
        o.boyut?.let { x["boyut"] = it }
        o.tur?.let { x["tur"] = it }
        return x
    }

    fun write(m: Dalga3bMessage, out: MutableMap<String, Any?>) {
        fun put(k: String, v: Any?) { if (v != null) out[k] = v }
        when (m) {
            is MacNotif -> {
                out["t"] = "mac.notif"; out["anahtar"] = m.anahtar; out["uygulama"] = m.uygulama; out["paket"] = m.paket
                put("baslik", m.baslik); put("alt", m.alt); put("metin", m.metin); out["zaman"] = m.zaman
            }
            is MacDosyaListe -> { out["t"] = "macdosya.liste"; out["yol"] = m.yol; put("ofset", m.ofset); put("adet", m.adet) }
            is MacDosyaSayfa -> {
                out["t"] = "macdosya.sayfa"; out["yol"] = m.yol; out["ofset"] = m.ofset; out["toplam"] = m.toplam; out["son"] = m.son
                out["ogeler"] = m.ogeler.map { ogeMap(it) }
            }
            is MacDosyaIste -> { out["t"] = "macdosya.iste"; out["yollar"] = m.yollar }
            is MacDosyaKucuk -> { out["t"] = "macdosya.kucuk"; out["yol"] = m.yol; put("jpeg", m.jpeg) }
            is MacDosyaOnizle -> { out["t"] = "macdosya.onizle"; out["yol"] = m.yol; put("en", m.en) }
            is MacDosyaOnizleme -> {
                out["t"] = "macdosya.onizleme"; out["yol"] = m.yol; out["jpeg"] = m.jpeg; out["w"] = m.w; out["h"] = m.h; put("tur", m.tur); put("sayfa", m.sayfa)
            }
            is EkranIste -> { out["t"] = "ekran.iste"; put("en", m.en); put("kalite", m.kalite) }
            is EkranGoruntu -> { out["t"] = "ekran.goruntu"; out["jpeg"] = m.jpeg; out["w"] = m.w; out["h"] = m.h; out["zaman"] = m.zaman }
            is KonumIste -> out["t"] = "konum.iste"
            is Konum -> {
                out["t"] = "konum"; out["lat"] = m.lat; out["lon"] = m.lon; out["dogruluk"] = m.dogruluk; out["zaman"] = m.zaman; put("pil", m.pil)
            }
        }
    }

    /** Bolum 23 tipi degilse null. */
    fun decode(t: String, o: Fields, id: Long?): PeerMessage? = when (t) {
        "mac.notif" -> MacNotif(
            o.strOrNumber("anahtar"), o.str("uygulama"), o.str("paket"), o.strOpt("baslik"), o.strOpt("alt"), o.strOpt("metin"), o.long("zaman"), id,
        )
        "macdosya.liste" -> MacDosyaListe(o.str("yol"), o.intOpt("ofset"), o.intOpt("adet"), id)
        "macdosya.sayfa" -> MacDosyaSayfa(
            o.str("yol"), o.int("ofset"), o.int("toplam"), o.bool("son"),
            o.listOpt("ogeler").orEmpty().map {
                val f = Fields(it as? Map<*, *> ?: throw PeerProtocolException("oge nesne degil"))
                DosyaOge(f.str("ad"), f.bool("klasor"), f.longOpt("boyut"), f.longOpt("degisme") ?: 0L, f.strOpt("tur"))
            }, id,
        )
        "macdosya.iste" -> MacDosyaIste(o.listOpt("yollar").orEmpty().mapNotNull { it as? String }, id)
        "macdosya.kucuk" -> MacDosyaKucuk(o.str("yol"), o.strOpt("jpeg"), id)
        "macdosya.onizle" -> MacDosyaOnizle(o.str("yol"), o.intOpt("en"), id)
        "macdosya.onizleme" -> MacDosyaOnizleme(o.str("yol"), o.str("jpeg"), o.int("w"), o.int("h"), o.strOpt("tur"), o.intOpt("sayfa"), id)
        "ekran.iste" -> EkranIste(o.intOpt("en"), o.doubleOpt("kalite"), id)
        "ekran.goruntu" -> EkranGoruntu(o.str("jpeg"), o.int("w"), o.int("h"), o.long("zaman"), id)
        "konum.iste" -> KonumIste(id)
        "konum" -> Konum(o.dbl("lat"), o.dbl("lon"), o.dbl("dogruluk"), o.long("zaman"), o.intOpt("pil"), id)
        else -> null
    }
}
