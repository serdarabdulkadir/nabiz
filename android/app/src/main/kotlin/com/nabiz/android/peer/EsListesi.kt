package com.nabiz.android.peer

import java.security.MessageDigest
import java.util.Base64

// docs/protokol.md bolum 26 + coklu cihaz plani bolum 2: es listesi veri modeli. Saf kural, android.* yok (masaustu de kullanir).
// Depolama (SharedPreferences, dosya) cagirana aittir: bu dosya yalniz metni cozer, birlestirir ve yazim plani uretir.

/** Esin kimligi: acik anahtar (65 bayt, base64). `cihazId` karsinin beyanidir, kimlik degildir. */
data class EsId(val anahtar: String) {
    fun bayt(): ByteArray = Base64.getDecoder().decode(anahtar)
    companion object {
        fun of(pub: ByteArray) = EsId(Base64.getEncoder().encodeToString(pub))
    }
}

/** Eslesmis tek cihaz. Kimlik `anahtar`dir (65 bayt); `cihazId` karsinin beyanidir ve ilk dogrulanmis hello'da sabitlenir. */
data class EsKaydi(
    val anahtar: ByteArray,
    val ad: String,
    val cihazId: String? = null,
    val model: String? = null,
    val platform: String? = null,
    val ozellikler: List<String>? = null,
    val eklendi: Long = 0L,
    val sonGorulme: Long? = null,
    val uzakAcik: Boolean = false,
    /** Es basina izinler (ozellik adi -> acik mi). Bos olmayan kayit yalniz acik yazilanlari acik sayar. */
    val izinler: Map<String, Boolean> = emptyMap(),
    val sonHost: String? = null,
    val sonPort: Int? = null,
    val uzakAdres: String? = null,
) {
    fun anahtariAyni(o: ByteArray) = anahtar.contentEquals(o)
    fun izinli(ad: String) = izinler[ad] == true
}

/** Eski tek-pin deposundaki (ayna) kayit: Mac `paired.json`, Android `pin_*`, masaustu `pin.properties`. */
class EskiPin(val anahtar: ByteArray, val ad: String, val cihazId: String? = null)

/**
 * `{surum:1, nesil, aynaAnahtar, birincil, esler:[]}`. Degismez: her islem yeni liste doner.
 * `birincil` tasinan ilk es ve varsayilan hedeftir; `aynaAnahtar` eski depoda yazili pindir (geri donus icin).
 */
data class EsListesi(
    val nesil: Long = 0L,
    val aynaAnahtar: ByteArray? = null,
    val birincil: ByteArray? = null,
    val esler: List<EsKaydi> = emptyList(),
    val surum: Int = 1,
) {
    companion object {
        /** Protokol ust siniri (bolum 26). */
        const val SINIR = 8
        /** Gecerli es siniri. Asama A: 1 (davranis degismez: yeni es eskisinin yerini alir). Asama B 8'e acilir; geri donus = 1. */
        @Volatile var enFazla = 1
            set(v) { field = v.coerceIn(1, SINIR) }

        /** Yeni eklenen es: yalniz durum ve onayli Aktar acik (bolum 26.4). */
        val YENI_ES_IZINLERI: Map<String, Boolean> = mapOf("durum" to true, "aktar" to true)

        fun coz(metin: String): EsListesi? {
            return try {
            val m = PeerJson.parse(metin) as? Map<*, *> ?: return null
            if ((m["surum"] as? Number)?.toInt() != 1) return null
            val esler = (m["esler"] as? List<*> ?: return null).map { kayitCoz(it as? Map<*, *> ?: return null) ?: return null }
            if (esler.size > SINIR || esler.map { b64(it.anahtar) }.toSet().size != esler.size) return null
            val birincil = (m["birincil"] as? String)?.let { Base64.getDecoder().decode(it) }
            if (birincil != null && esler.none { it.anahtariAyni(birincil) }) return null
            EsListesi(
                nesil = (m["nesil"] as? Number)?.toLong() ?: return null,
                aynaAnahtar = (m["aynaAnahtar"] as? String)?.let { Base64.getDecoder().decode(it) },
                birincil = birincil, esler = esler,
            )
        } catch (e: PeerProtocolException) { null } catch (e: IllegalArgumentException) { null } catch (e: ClassCastException) { null }
        }

        private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)

        private fun kayitCoz(o: Map<*, *>): EsKaydi? {
            val anahtar = Base64.getDecoder().decode(o["anahtar"] as? String ?: return null)
            if (!P256.isValidPoint(anahtar)) return null
            val izin = (o["izinler"] as? Map<*, *>)?.entries?.associate { (k, v) -> (k as String) to (v as? Boolean ?: return null) } ?: emptyMap()
            return EsKaydi(
                anahtar = anahtar, ad = o["ad"] as? String ?: return null, cihazId = o["cihazId"] as? String,
                model = o["model"] as? String, platform = o["platform"] as? String,
                ozellikler = (o["ozellikler"] as? List<*>)?.filterIsInstance<String>(),
                eklendi = (o["eklendi"] as? Number)?.toLong() ?: 0L, sonGorulme = (o["sonGorulme"] as? Number)?.toLong(),
                uzakAcik = o["uzakAcik"] as? Boolean ?: false, izinler = izin,
                sonHost = o["sonHost"] as? String, sonPort = (o["sonPort"] as? Number)?.toInt(), uzakAdres = o["uzakAdres"] as? String,
            )
        }

        /** Eski pinden tek kayitli liste (kural 1). Izinler cagirandan: bugunku genel ayarlar. */
        fun eskiPindenUret(p: EskiPin, izinler: Map<String, Boolean>, simdi: Long) = EsListesi(
            nesil = 1, aynaAnahtar = p.anahtar, birincil = p.anahtar,
            esler = listOf(EsKaydi(p.anahtar, p.ad, cihazId = p.cihazId, eklendi = simdi, izinler = izinler)),
        )
    }

    fun metin(): String = PeerJson.write(mapOf(
        "surum" to surum, "nesil" to nesil,
        "aynaAnahtar" to aynaAnahtar?.let(::b64), "birincil" to birincil?.let(::b64),
        "esler" to esler.map { e ->
            mapOf(
                "anahtar" to b64(e.anahtar), "ad" to e.ad, "cihazId" to e.cihazId, "model" to e.model, "platform" to e.platform,
                "ozellikler" to e.ozellikler, "eklendi" to e.eklendi, "sonGorulme" to e.sonGorulme, "uzakAcik" to e.uzakAcik,
                "izinler" to e.izinler, "sonHost" to e.sonHost, "sonPort" to e.sonPort, "uzakAdres" to e.uzakAdres,
            )
        },
    ))

    fun bul(anahtar: ByteArray): EsKaydi? = esler.firstOrNull { it.anahtariAyni(anahtar) }
    val birincilKayit: EsKaydi? get() = birincil?.let(::bul)
    val anahtarlar: List<ByteArray> get() = esler.map { it.anahtar }

    /**
     * Es ekler. Anahtar zaten varsa bilgileri yenilenir (izinler, eklenme zamani korunur). Liste doluysa: `enFazla == 1` ise
     * eski tek-es davranisi (yeni es eskisinin yerini alir), aksi halde `null` (dolu; cagiran kullaniciya soyler).
     * Yeni es `izinler` verilmediyse [YENI_ES_IZINLERI] alir.
     */
    fun ekle(kayit: EsKaydi, enFazla: Int = EsListesi.enFazla): EsListesi? {
        val mevcut = bul(kayit.anahtar)
        if (mevcut != null) {
            val yeni = kayit.copy(izinler = mevcut.izinler, eklendi = mevcut.eklendi, uzakAcik = mevcut.uzakAcik, cihazId = mevcut.cihazId ?: kayit.cihazId)
            return kopya(esler.map { if (it.anahtariAyni(kayit.anahtar)) yeni else it })
        }
        val yeni = if (kayit.izinler.isEmpty()) kayit.copy(izinler = YENI_ES_IZINLERI) else kayit
        val sinir = enFazla.coerceIn(1, SINIR)
        if (esler.size >= sinir) {
            // Tek-es davranisi yalniz tam 1 kayitliyken; B'den donuste >1 kayit varsa silinmez, yeni es eklenmez.
            if (sinir != 1 || esler.size > 1) return null
            return kopya(listOf(yeni), birincil = yeni.anahtar)
        }
        return kopya(esler + yeni, birincil = birincil ?: yeni.anahtar)
    }

    /** Kural 4: kayit listeden duser; birincil kaldiysa ilk kalana, kalmadiysa yok. Cagiran liste, yedek ve aynayi birlikte yazar. */
    fun unut(anahtar: ByteArray): EsListesi {
        if (bul(anahtar) == null) return this
        val kalan = esler.filterNot { it.anahtariAyni(anahtar) }
        val b = if (birincil != null && !birincil.contentEquals(anahtar)) birincil else kalan.firstOrNull()?.anahtar
        return kopya(kalan, birincil = b)
    }

    fun birincilYap(anahtar: ByteArray): EsListesi = if (bul(anahtar) == null || birincil?.contentEquals(anahtar) == true) this else kopya(esler, birincil = anahtar)

    fun izinAyarla(anahtar: ByteArray, ozellik: String, acik: Boolean): EsListesi {
        val k = bul(anahtar) ?: return this
        if (k.izinler[ozellik] == acik) return this
        return kopya(esler.map { if (it === k) it.copy(izinler = it.izinler + (ozellik to acik)) else it })
    }

    /** Kural 5: `cihazId` ilk dogrulanmis hello'da sabitlenir; sonra degisirse ya da baska esin id'siyse yok sayilir. */
    fun cihazIdSabitle(anahtar: ByteArray, id: String): EsListesi {
        val k = bul(anahtar) ?: return this
        if (k.cihazId != null || id.isBlank()) return this
        if (esler.any { it !== k && it.cihazId.equals(id, ignoreCase = true) }) return this
        return kopya(esler.map { if (it === k) it.copy(cihazId = id) else it })
    }

    /** Kural 5: ayni `cihazId`, farkli anahtar. Eski kayit otomatik silinmez; arayuz "eski kaydi kaldir" onerir. */
    fun eskiKayitOnerisi(yeniAnahtar: ByteArray, cihazId: String): EsKaydi? =
        esler.firstOrNull { it.cihazId.equals(cihazId, ignoreCase = true) && !it.anahtariAyni(yeniAnahtar) }

    /** Eski pin deposuna yazilacak ayna (birincil es); liste bossa null = eski kayit silinir. */
    fun ayna(): EskiPin? = birincilKayit?.let { EskiPin(it.anahtar, it.ad, it.cihazId) }

    /**
     * Depoya yazim plani: liste ve yedek AYNI icerik (yarim yazimda `nesil` buyuk olan kazanir).
     * Cagiran adimlari [YazimPlani.SIRA] sirasiyla yazar: 1) eski pin (ayna; null ise sil), 2) liste, 3) yedek.
     * Sira onemli: liste once yazilip cokerse silinen es eski pinden [EsYukleyici.birlestir] ile diriltilir;
     * eski pin once yazilirsa yarim kalan yazim acilista dogru sonuca birlesir (unut ve yerine gecme dahil).
     */
    fun yazimPlani(): YazimPlani = if (esler.isEmpty()) YazimPlani(null, null, null) else metin().let { YazimPlani(it, it, ayna()) }

    internal fun kopya(esler: List<EsKaydi>, birincil: ByteArray? = this.birincil): EsListesi {
        val b = birincil?.takeIf { p -> esler.any { it.anahtariAyni(p) } } ?: esler.firstOrNull()?.anahtar
        return copy(nesil = nesil + 1, esler = esler, birincil = b, aynaAnahtar = b)
    }
}

class YazimPlani(val listeMetni: String?, val yedekMetni: String?, val eskiPin: EskiPin?) {
    enum class Adim { ESKI_PIN, LISTE, YEDEK }
    companion object { val SIRA = listOf(Adim.ESKI_PIN, Adim.LISTE, Adim.YEDEK) }
}

enum class EsKaynak { LISTE, YEDEK, ESKI_PIN }

/**
 * @param bozuk okunamayan kopyalar: cagiran `.bozuk` adiyla saklar (silmez).
 * @param bozukVeEsYok kopya vardi ama hicbiri okunamadi ve eski pin de yok: "eslesme yok" DENMEZ, kullaniciya hata gosterilir.
 * @param yazilmali birlestirme listeyi degistirdi ya da iyilestirme gerekiyor: cagiran [EsListesi.yazimPlani] ile yazar.
 */
class YuklemeSonucu(
    val liste: EsListesi?, val kaynak: EsKaynak?, val bozuk: List<EsKaynak>, val bozukVeEsYok: Boolean, val yazilmali: Boolean,
)

/** Kural 1-3: acilista liste, yedek ve eski pin bir arada degerlendirilir. */
object EsYukleyici {
    fun yukle(
        listeMetni: String?, yedekMetni: String?, eskiPin: EskiPin?,
        tasinanIzinler: Map<String, Boolean>, simdi: Long,
    ): YuklemeSonucu {
        val a = listeMetni?.let(EsListesi::coz)
        val b = yedekMetni?.let(EsListesi::coz)
        val bozuk = buildList {
            if (listeMetni != null && a == null) add(EsKaynak.LISTE)
            if (yedekMetni != null && b == null) add(EsKaynak.YEDEK)
        }
        val secilen: Pair<EsListesi, EsKaynak>? = when {
            a != null && (b == null || a.nesil >= b.nesil) -> a to EsKaynak.LISTE
            b != null -> b to EsKaynak.YEDEK
            else -> null
        }
        if (secilen == null) {
            if (eskiPin == null) return YuklemeSonucu(null, null, bozuk, bozuk.isNotEmpty(), false)
            return YuklemeSonucu(EsListesi.eskiPindenUret(eskiPin, tasinanIzinler, simdi), EsKaynak.ESKI_PIN, bozuk, false, true)
        }
        val (liste, kaynak) = secilen
        val birlesik = birlestir(liste, eskiPin, simdi)
        // Iki kopya farkliysa (yarim yazim) ya da biri bozuksa kazanan her ikisine de yazilir.
        val yazilmali = birlesik !== liste || kaynak == EsKaynak.YEDEK || bozuk.isNotEmpty() || (a != null && b != null && a.metin() != b.metin())
        return YuklemeSonucu(birlesik.takeIf { it.esler.isNotEmpty() }, kaynak, bozuk, false, yazilmali)
    }

    /** Kural 3: eski surumde yapilan degisiklikler listeye islenir. Degisiklik yoksa AYNI nesne doner. */
    internal fun birlestir(l: EsListesi, eskiPin: EskiPin?, simdi: Long): EsListesi {
        val ayna = l.aynaAnahtar
        if (eskiPin == null) {
            // Ayna vardi, eski pin yok: kullanici onu eski surumde sildi; listeden de duser.
            return if (ayna != null && l.bul(ayna) != null) l.unut(ayna) else l
        }
        val kayitli = l.bul(eskiPin.anahtar)
        if (kayitli == null) {
            // Eski surumde baska es eslesti: eski sahip (ayna) o surumde yerinden edilmis demektir (24.2 madde 7).
            var x = l
            if (ayna != null && !ayna.contentEquals(eskiPin.anahtar) && x.bul(ayna) != null) x = x.unut(ayna)
            val k = EsKaydi(eskiPin.anahtar, eskiPin.ad, cihazId = eskiPin.cihazId, eklendi = simdi, izinler = EsListesi.YENI_ES_IZINLERI)
            val yeni = x.ekle(k, EsListesi.SINIR) ?: return x
            return yeni.birincilYap(eskiPin.anahtar)
        }
        var x = l
        if (kayitli.cihazId == null && eskiPin.cihazId != null) x = x.cihazIdSabitle(eskiPin.anahtar, eskiPin.cihazId)
        // Eski surum listedeki baska bir esi pinlediyse (ya da yarim kalan unut yazimi): eski ayna yerinden edilmistir, o es birincil olur.
        if (ayna != null && !ayna.contentEquals(eskiPin.anahtar) && x.bul(ayna) != null) x = x.unut(ayna)
        if (x.birincil?.contentEquals(eskiPin.anahtar) != true) x = x.birincilYap(eskiPin.anahtar)
        return x
    }
}

/**
 * Pano yankisini onleyen son yazilan ozetler (plan bolum 4): eslerden gelip yerel panoya YAZILAN metinler tutulur;
 * degisim olayinda bunlardan biri gorulurse yayilmaz. Yalniz son [kapasite] kayit ve [sureMs] icindekiler gecerli.
 * Metin SHA-256 ozeti olarak tutulur, satir sonlari `\n`'e cevrilir.
 */
class PanoHalkasi(private val kapasite: Int = 16, private val sureMs: Long = 60_000L) {
    private class Kayit(val ozet: String, val zaman: Long)
    private val kayitlar = ArrayDeque<Kayit>()

    @Synchronized fun yazildi(metin: String, simdi: Long) {
        temizle(simdi)
        kayitlar.addLast(Kayit(ozet(metin), simdi))
        while (kayitlar.size > kapasite) kayitlar.removeFirst()
    }

    /** Yerel kopya olayi: `true` = bir esten yazdigimiz metin degil, yayilabilir. */
    @Synchronized fun yayilmali(metin: String, simdi: Long): Boolean {
        temizle(simdi)
        val o = ozet(metin)
        return kayitlar.none { it.ozet == o }
    }

    private fun temizle(simdi: Long) { while (kayitlar.isNotEmpty() && simdi - kayitlar.first().zaman > sureMs) kayitlar.removeFirst() }

    private fun ozet(metin: String): String {
        val n = metin.replace("\r\n", "\n").replace('\r', '\n')
        return MessageDigest.getInstance("SHA-256").digest(n.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }
}
