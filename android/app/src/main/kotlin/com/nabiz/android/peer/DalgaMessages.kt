package com.nabiz.android.peer

// docs/protokol.md bolum 19: dosyalar (19.1), foto yedekleme durumu (19.2), SMS (19.3). Alan adlari Mac tarafiyla ayni.

/** `degisme` epoch sn; `boyut` yalniz dosyada; `tur` MIME (biliniyorsa). */
data class DosyaOge(val ad: String, val klasor: Boolean, val boyut: Long? = null, val degisme: Long = 0L, val tur: String? = null)

/** `zaman` epoch sn; `son` en cok 200 karakter. `kid` = thread_id. */
data class SmsKonusma(val kid: String, val numara: String, val kisiAdi: String?, val son: String, val zaman: Long, val okunmamis: Int)

/** `durum`: gonderildi / basarisiz / bekliyor (giden mesajda). */
data class SmsMesaj(val mid: String, val gelen: Boolean, val metin: String, val zaman: Long, val durum: String? = null)

sealed class DalgaMessage : PeerMessage()

// --- 19.1 ---
/** mac->tel. `yol` kokten goreli ("" = kok); `ofset` 0, `adet` 200 (en cok 500). */
data class DosyaListe(val yol: String, val ofset: Int? = null, val adet: Int? = null, override val id: Long? = null) : DalgaMessage()
data class DosyaSayfa(
    val yol: String, val ofset: Int, val toplam: Int, val son: Boolean, val ogeler: List<DosyaOge>, override val id: Long? = null,
) : DalgaMessage()
/** mac->tel: en cok 200 yol; klasor ozyinelemeli en cok 2000 dosya. */
data class DosyaIste(val yollar: List<String>, override val id: Long? = null) : DalgaMessage()
/** Istek: yalniz `yol`; yanit: `jpeg` (base64, en cok 32 KiB) gorsel/video degilse yok. */
data class DosyaKucuk(val yol: String, val jpeg: String? = null, override val id: Long? = null) : DalgaMessage() {
    override fun toString() = "DosyaKucuk(yol=$yol)"
}

// --- 19.2 ---
data class YedekDurum(val bekleyen: Int, val toplam: Int, val son: Long? = null, val calisiyor: Boolean = false, override val id: Long? = null) : DalgaMessage()

// --- 19.3 --- (icerik: gunluge yazilmaz)
data class SmsKonusmalar(val ofset: Int? = null, val adet: Int? = null, override val id: Long? = null) : DalgaMessage()
data class SmsKonusmaSayfa(
    val ofset: Int, val toplam: Int, val son: Boolean, val konusmalar: List<SmsKonusma>, override val id: Long? = null,
) : DalgaMessage() { override fun toString() = "SmsKonusmaSayfa(n=${konusmalar.size})" }
data class SmsMesajlar(val kid: String, val once: Long? = null, val adet: Int? = null, override val id: Long? = null) : DalgaMessage()
data class SmsMesajSayfa(val kid: String, val mesajlar: List<SmsMesaj>, val son: Boolean, override val id: Long? = null) : DalgaMessage() {
    override fun toString() = "SmsMesajSayfa(n=${mesajlar.size})"
}
data class SmsGelen(val kid: String, val numara: String, val kisiAdi: String?, val mesaj: SmsMesaj, override val id: Long? = null) : DalgaMessage() {
    override fun toString() = "SmsGelen"
}
data class SmsGonder(val istekId: String, val numara: String, val metin: String, override val id: Long? = null) : DalgaMessage() {
    override fun toString() = "SmsGonder(istekId=$istekId)"
}
/** `durum`: gonderildi / basarisiz. */
data class SmsSonuc(val istekId: String, val durum: String, val mid: String? = null, override val id: Long? = null) : DalgaMessage()

// --- Bolum 21: telefon kontrolu ---
/** mac->tel. `eylem`: kilitle / uyandir / sessiz / titresim / sesli. */
data class TelCmd(val eylem: String, override val id: Long? = null) : DalgaMessage()
/** tel->mac. `sonuc`: tamam / izin_yok / kapali / hata. */
data class TelCmdResult(val eylem: String, val sonuc: String, override val id: Long? = null) : DalgaMessage()
/** tel->mac. `zilModu`: sesli / titresim / sessiz. */
data class TelState(val kilitli: Boolean, val ekranAcik: Boolean, val zilModu: String, override val id: Long? = null) : DalgaMessage()

internal object DalgaCodec {
    private fun mesajMap(m: SmsMesaj): Map<String, Any?> {
        val x = hashMapOf<String, Any?>("mid" to m.mid, "gelen" to m.gelen, "metin" to m.metin, "zaman" to m.zaman)
        m.durum?.let { x["durum"] = it }
        return x
    }

    private fun mesaj(f: Fields) = SmsMesaj(f.str("mid"), f.bool("gelen"), f.str("metin"), f.long("zaman"), f.strOpt("durum"))

    private fun objs(f: Fields, k: String, what: String): List<Fields> =
        f.listOpt(k).orEmpty().map { Fields(it as? Map<*, *> ?: throw PeerProtocolException("$what nesne degil")) }

    fun write(m: DalgaMessage, out: MutableMap<String, Any?>) {
        fun put(k: String, v: Any?) { if (v != null) out[k] = v }
        when (m) {
            is DosyaListe -> { out["t"] = "dosya.liste"; out["yol"] = m.yol; put("ofset", m.ofset); put("adet", m.adet) }
            is DosyaSayfa -> {
                out["t"] = "dosya.sayfa"; out["yol"] = m.yol; out["ofset"] = m.ofset; out["toplam"] = m.toplam; out["son"] = m.son
                out["ogeler"] = m.ogeler.map { o ->
                    val x = hashMapOf<String, Any?>("ad" to o.ad, "klasor" to o.klasor, "degisme" to o.degisme)
                    o.boyut?.let { x["boyut"] = it }
                    o.tur?.let { x["tur"] = it }
                    x
                }
            }
            is DosyaIste -> { out["t"] = "dosya.iste"; out["yollar"] = m.yollar }
            is DosyaKucuk -> { out["t"] = "dosya.kucuk"; out["yol"] = m.yol; put("jpeg", m.jpeg) }
            is YedekDurum -> {
                out["t"] = "yedek.durum"; out["bekleyen"] = m.bekleyen; out["toplam"] = m.toplam; put("son", m.son); out["calisiyor"] = m.calisiyor
            }
            is SmsKonusmalar -> { out["t"] = "sms.konusmalar"; put("ofset", m.ofset); put("adet", m.adet) }
            is SmsKonusmaSayfa -> {
                out["t"] = "sms.konusmaSayfa"; out["ofset"] = m.ofset; out["toplam"] = m.toplam; out["son"] = m.son
                out["konusmalar"] = m.konusmalar.map { k ->
                    val x = hashMapOf<String, Any?>("kid" to k.kid, "numara" to k.numara, "son" to k.son, "zaman" to k.zaman, "okunmamis" to k.okunmamis)
                    k.kisiAdi?.let { x["kisiAdi"] = it }
                    x
                }
            }
            is SmsMesajlar -> { out["t"] = "sms.mesajlar"; out["kid"] = m.kid; put("once", m.once); put("adet", m.adet) }
            is SmsMesajSayfa -> { out["t"] = "sms.mesajSayfa"; out["kid"] = m.kid; out["son"] = m.son; out["mesajlar"] = m.mesajlar.map { mesajMap(it) } }
            is SmsGelen -> { out["t"] = "sms.gelen"; out["kid"] = m.kid; out["numara"] = m.numara; put("kisiAdi", m.kisiAdi); out["mesaj"] = mesajMap(m.mesaj) }
            is SmsGonder -> { out["t"] = "sms.gonder"; out["istekId"] = m.istekId; out["numara"] = m.numara; out["metin"] = m.metin }
            is TelCmd -> { out["t"] = "tel.cmd"; out["eylem"] = m.eylem }
            is TelCmdResult -> { out["t"] = "tel.cmd.result"; out["eylem"] = m.eylem; out["sonuc"] = m.sonuc }
            is TelState -> { out["t"] = "tel.state"; out["kilitli"] = m.kilitli; out["ekranAcik"] = m.ekranAcik; out["zilModu"] = m.zilModu }
            is SmsSonuc -> { out["t"] = "sms.sonuc"; out["istekId"] = m.istekId; out["durum"] = m.durum; put("mid", m.mid) }
        }
    }

    /** Bolum 19 tipi degilse null. */
    fun decode(t: String, o: Fields, id: Long?): PeerMessage? = when (t) {
        "dosya.liste" -> DosyaListe(o.str("yol"), o.intOpt("ofset"), o.intOpt("adet"), id)
        "dosya.sayfa" -> DosyaSayfa(
            o.str("yol"), o.int("ofset"), o.int("toplam"), o.bool("son"),
            objs(o, "ogeler", "oge").map { DosyaOge(it.str("ad"), it.bool("klasor"), it.longOpt("boyut"), it.longOpt("degisme") ?: 0L, it.strOpt("tur")) }, id,
        )
        "dosya.iste" -> DosyaIste(o.listOpt("yollar").orEmpty().mapNotNull { it as? String }, id)
        "dosya.kucuk" -> DosyaKucuk(o.str("yol"), o.strOpt("jpeg"), id)
        "yedek.durum" -> YedekDurum(o.int("bekleyen"), o.int("toplam"), o.longOpt("son"), o.boolOpt("calisiyor"), id)
        "sms.konusmalar" -> SmsKonusmalar(o.intOpt("ofset"), o.intOpt("adet"), id)
        "sms.konusmaSayfa" -> SmsKonusmaSayfa(
            o.int("ofset"), o.int("toplam"), o.bool("son"),
            objs(o, "konusmalar", "konusma").map { SmsKonusma(it.str("kid"), it.str("numara"), it.strOpt("kisiAdi"), it.str("son"), it.long("zaman"), it.int("okunmamis")) }, id,
        )
        "sms.mesajlar" -> SmsMesajlar(o.str("kid"), o.longOpt("once"), o.intOpt("adet"), id)
        "sms.mesajSayfa" -> SmsMesajSayfa(o.str("kid"), objs(o, "mesajlar", "mesaj").map { mesaj(it) }, o.bool("son"), id)
        "sms.gelen" -> SmsGelen(o.str("kid"), o.str("numara"), o.strOpt("kisiAdi"), mesaj(Fields(o.map("mesaj"))), id)
        "sms.gonder" -> SmsGonder(o.str("istekId"), o.str("numara"), o.str("metin"), id)
        "sms.sonuc" -> SmsSonuc(o.str("istekId"), o.str("durum"), o.strOpt("mid"), id)
        "tel.cmd" -> TelCmd(o.str("eylem"), id)
        "tel.cmd.result" -> TelCmdResult(o.str("eylem"), o.str("sonuc"), id)
        "tel.state" -> TelState(o.bool("kilitli"), o.bool("ekranAcik"), o.str("zilModu"), id)
        else -> null
    }
}
