package com.nabiz.android.bulut

import com.nabiz.android.dil.t
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarNames
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.PeerJson
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.security.PrivateKey

// Bulut oda host'u (telefon): misafir el sikismalari, izinler, teklifler, yukleme / indirme ve akis kontrolu.
// Ag yok: gelen role cerceveleri `metin` / `ikili` ile verilir, giden cerceveler `gonder` ile cikar.
// Tum genel cagrilar tek kilit altindadir. Mac'teki BulutOdaHub.swift'in karsiligi (docs/protokol.md bolum 16).

/** Telefondan misafire sunulan dosya (`ac`: her cagrida yeni okuma akisi). */
class BulutOdaDosya(val ad: String, val tur: String, val boyut: Long, val degisme: Long?, val ac: () -> InputStream)

enum class BulutOdaIzin { BEKLIYOR, IZINLI, REDDEDILDI }

sealed class BulutOdaOlay {
    class IstemciYeni(val cid: String, val ad: String, val glif: String) : BulutOdaOlay()
    class IstemciGeri(val cid: String, val ad: String, val glif: String) : BulutOdaOlay()
    class IstemciGitti(val cid: String) : BulutOdaOlay()
    class Teklif(val aid: String, val cid: String, val dosyalar: List<AktarFile>, val otomatik: Boolean) : BulutOdaOlay()
    class Ilerleme(val aid: String, val bayt: Long) : BulutOdaOlay()
    class DosyaBitti(val aid: String, val fid: Int, val konum: String) : BulutOdaOlay()
    class TeklifBitti(val aid: String, val hatali: Int) : BulutOdaOlay()
    class Iptal(val id: String, val neden: String) : BulutOdaOlay()
    class GonderIlerleme(val cid: String, val fid: Int, val bayt: Long) : BulutOdaOlay()
    class GonderBitti(val cid: String, val fid: Int) : BulutOdaOlay()
    object Bitti : BulutOdaOlay()
}

class BulutOdaHub(
    private val k: ByteArray,
    private val telefonAdi: String,
    private val ttlMs: Long = 900_000,
    private val simdi: () -> Long = { System.currentTimeMillis() },
    private val depo: AktarStorage,
    private val yerVar: (Long) -> Boolean = { true },
    private val otomatikKabul: () -> Boolean = { false },
    private val onEvent: (BulutOdaOlay) -> Unit,
    private val gonder: (ByteArray) -> Unit,
    /** Role giden kuyrugunda bekleyen bayt (OkHttp kuyrugu 16 MiB'i asmasin diye pompalama durur). */
    private val kuyruk: () -> Long = { 0L },
    private val gecici: () -> Pair<PrivateKey, ByteArray> = { val (r, p) = P256.generate(); P256.privateKeyFromRaw(r) to p },
    private val unutKayit: (String) -> Unit = {},
) {
    companion object {
        /** Bulut misafirlerin cid'leri bu onekle baslar. */
        const val CID_ONEK = "o-"
        const val MAKS_DOSYA_TEKLIF = 500
        /** Tek dosya ust siniri (1 TB); asan teklif reddedilir. */
        const val MAKS_DOSYA_BOYUT = 1L shl 40
        /** Pompalama, role kuyrugu bu degerin altindayken ilerler. Kuyruk 100 ms'lik `tik`le yeniden dolduruldugundan
         *  esik / 100 ms ust hiz tavanidir: 8 MiB = ~80 MiB/sn (eskiden 4 MiB = ~40). OkHttp 16 MiB'te kapatir; en cok 8 MiB + 1 parca. */
        const val KUYRUK_ESIK = 8L shl 20

        fun cid(pub: ByteArray): String =
            CID_ONEK + MessageDigest.getInstance("SHA-256").digest(pub).copyOf(8).joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }

    private class Misafir(var anahtar: BulutOdaAnahtar? = null, var gidenSayac: Long = 0, var gelenSayac: Long = 0, var cid: String? = null)

    private class OutItem(val fid: Int, val d: BulutOdaDosya)

    private class Istemci(var ua: String?, var durum: BulutOdaIzin = BulutOdaIzin.BEKLIYOR, var no: Long? = null) {
        val outbox = ArrayList<OutItem>()
    }

    private enum class TeklifDurum { BEKLIYOR, KABUL }

    private class Teklif(val cid: String, val dosyalar: List<AktarFile>) {
        var durum = TeklifDurum.BEKLIYOR
        val fids = ArrayList<Int>()
        var bitenBayt = 0L
        var tamam = 0
        var hatali = 0
    }

    private class Yukleme(val aid: String, val cid: String, val meta: AktarFile) {
        var yazici: Yazici? = null
        var sonOnay = 0L
    }

    private class Gonderim(val cid: String, val item: OutItem) {
        var akis: InputStream? = null
        var gonderilen = 0L
        var onaylanan = 0L
        var sonYollandi = false
    }

    /** Ardisik yazan dosya yazicisi (ofset tam `yazilan` olmali, boyut asilamaz). */
    private class Yazici(val partial: AktarPartial, val boyut: Long) {
        private var out: OutputStream? = partial.openAppend()
        var yazilan = 0L
            private set

        fun yaz(ofset: Long, bayt: ByteArray) {
            val o = out ?: throw java.io.IOException("kapali")
            if (ofset != yazilan) throw java.io.IOException("ofset uyusmuyor")
            if (yazilan + bayt.size > boyut) throw java.io.IOException("tasma")
            o.write(bayt)
            yazilan += bayt.size
        }

        /** Boyut tam ise kaydi son adina tasir (konum), degilse null. */
        fun bitir(): String? {
            if (yazilan != boyut) return null
            out?.close(); out = null
            return partial.commit()
        }

        fun kapat(sil: Boolean) {
            try { out?.close() } catch (_: Exception) { }
            out = null
            if (sil) partial.discard()
        }
    }

    private val lock = Any()
    private val misafirler = HashMap<Long, Misafir>()
    private val istemciler = HashMap<String, Istemci>()
    private val teklifler = HashMap<String, Teklif>()
    private val yuklemeler = HashMap<Int, Yukleme>()
    private val gonderimler = HashMap<Int, Gonderim>()
    private var sonrakiFid = 0
    private var kapali = false
    @Volatile private var bitis: Long = simdi() + ttlMs

    /** Bagli misafir yoksa son etkinlikten `ttlMs` sonra; bagli misafir varken suresizdir (Long.MAX_VALUE). */
    val sonKullanma: Long get() = bitis

    // --- Ag girdileri ---------------------------------------------------------------------------------------------

    /** Roleden metin kontrol mesaji: {"t":"katildi","no":n} / {"t":"ayrildi","no":n}. */
    fun metin(s: String): Unit = synchronized(lock) {
        if (kapali) return
        val o = try { PeerJson.parse(s) as? Map<*, *> } catch (_: Exception) { null } ?: return
        val t = o["t"] as? String ?: return
        val no = (o["no"] as? Number)?.toLong()?.and(0xFFFF_FFFFL)
        when (t) {
            "katildi" -> { if (no != null && misafirler[no] == null) misafirler[no] = Misafir(); tazele() }
            "ayrildi" -> if (no != null) ayrildi(no)
        }
    }

    /** Roleden ikili mesaj: misafirNo(u32 BE) || yuk. */
    fun ikili(veri: ByteArray): Unit = synchronized(lock) {
        if (kapali || veri.size > BulutOdaSabit.MAKS_MESAJ + 4) return
        val (no, yuk) = BulutOdaRole.misafirCercevesiCoz(veri) ?: return
        if (no == 0L || no == BulutOdaSabit.HEPSI) return
        if (yuk.isNotEmpty() && yuk[0].toInt() == 0x7B) { merhaba(no, yuk); return }
        val m = misafirler[no] ?: return
        val a = m.anahtar ?: return
        // Cozme hatasi, sayac tekrari / geri gitmesi ya da kisa paket olumcul: misafirin oturumu dusurulur.
        val (sayac, acik) = try { BulutOdaKripto.ac(yuk, a.gh, m.gelenSayac) } catch (_: BulutOdaHata) { guvenlikIhlali(no); return }
        m.gelenSayac = sayac
        tazele()
        when (val ic = BulutOdaIcerik.coz(acik)) {
            is BulutOdaIcerik.Json -> {
                val o = try { PeerJson.parse(String(ic.veri, Charsets.UTF_8)) as? Map<*, *> } catch (_: Exception) { null } ?: return
                val t = o["t"] as? String ?: return
                kontrol(no, t, o)
            }
            is BulutOdaIcerik.Parca -> parca(no, ic.fid.toInt(), ic.ofset, ic.bayt)
            null -> {}
        }
        tazele()
    }

    /** Host baglantisi koptu: tum misafirler gitti sayilir (role yeniden baglaninca katildi + yeni el sikisma gelir). */
    fun koptu(): Unit = synchronized(lock) {
        for (no in misafirler.keys.toList()) ayrildi(no)
        misafirler.clear()
        tazele()
    }

    /** Periyodik: role kuyrugu bosaldikca indirmeleri ilerletir. */
    fun tik(): Unit = synchronized(lock) {
        if (kapali) return
        for (fid in gonderimler.keys.toList()) pompala(fid)
    }

    // --- Telefon eylemleri ----------------------------------------------------------------------------------------

    fun izin(cid: String, ok: Boolean): Unit = synchronized(lock) {
        val c = istemciler[cid] ?: return
        if (c.durum == BulutOdaIzin.REDDEDILDI) return
        c.durum = if (ok) BulutOdaIzin.IZINLI else BulutOdaIzin.REDDEDILDI
        if (!ok) aktarimlariKes(cid, t("Bağlantı kesildi"))
        durumYolla(cid)
        if (ok) gelenYolla(cid)
    }

    /**
     * Tarayiciyi unutur: izin kaydi silinir, aktarimlari kesilir; bagliysa ona "reddedildi" bildirilir ve oturumu dusurulur
     * (yeni el sikisma gelene dek mesajlari yok sayilir). Ayni tarayici tekrar gelirse izin yeniden sorulur. Kayit varsa true.
     */
    fun unut(cid: String): Boolean = synchronized(lock) {
        val c = istemciler[cid] ?: return false
        aktarimlariKes(cid, t("Tarayıcı unutuldu"))
        val no = c.no
        if (no != null) {
            c.durum = BulutOdaIzin.REDDEDILDI
            durumYolla(cid)
            misafirler[no] = Misafir()
        }
        istemciler.remove(cid)
        tazele()
        true
    }

    fun karar(aid: String, kabul: Boolean): Unit = synchronized(lock) {
        val o = teklifler[aid] ?: return
        if (o.durum != TeklifDurum.BEKLIYOR || kapali) return
        if (!kabul) {
            teklifler.remove(aid)
            yolla(o.cid, mapOf("t" to "yanit", "aid" to aid, "kabul" to false, "neden" to "reddedildi"))
            return
        }
        // Tasma eksiye donup yer kontrolunu gecmesin: tasarsa "yer yok".
        val toplam = com.nabiz.android.peer.AktarSpace.guvenliToplam(o.dosyalar.map { maxOf(0L, it.boyut) }) ?: Long.MAX_VALUE
        if (!yerVar(toplam)) {
            teklifler.remove(aid)
            yolla(o.cid, mapOf("t" to "yanit", "aid" to aid, "kabul" to false, "neden" to "yer_yok"))
            onEvent(BulutOdaOlay.Iptal(aid, t("Telefonda yer yok")))
            return
        }
        for (f in o.dosyalar) {
            val fid = sonrakiFid++
            o.fids += fid
            yuklemeler[fid] = Yukleme(aid, o.cid, f.copy(fid = fid))
        }
        o.durum = TeklifDurum.KABUL
        yolla(o.cid, mapOf("t" to "yanit", "aid" to aid, "kabul" to true, "fidler" to o.fids.toList()))
    }

    /** Kullanici gelen aktarimi iptal etti. */
    fun iptal(aid: String): Unit = synchronized(lock) {
        val o = teklifler[aid] ?: return
        yolla(o.cid, mapOf("t" to "iptal", "aid" to aid))
        teklifKapat(aid)
    }

    /** Telefondan misafire dosya sun; atanan fid'ler dosya sirasiyla doner. */
    fun sun(cid: String, dosyalar: List<BulutOdaDosya>): List<Int> = synchronized(lock) {
        val c = istemciler[cid] ?: return emptyList()
        if (c.durum != BulutOdaIzin.IZINLI) return emptyList()
        val ids = ArrayList<Int>()
        for (f in dosyalar) {
            val fid = sonrakiFid++
            c.outbox += OutItem(fid, f)
            ids += fid
        }
        gelenYolla(cid)
        ids
    }

    /** Kullanici gonderimi iptal etti: dosya listeden kalkar. */
    fun gonderIptal(cid: String, fid: Int): Unit = synchronized(lock) {
        gonderimler.remove(fid)?.let { try { it.akis?.close() } catch (_: Exception) { } }
        val c = istemciler[cid] ?: return
        c.outbox.removeAll { it.fid == fid }
        yolla(cid, mapOf("t" to "iptal", "fid" to fid))
        gelenYolla(cid)
    }

    fun durum(cid: String): BulutOdaIzin? = synchronized(lock) { istemciler[cid]?.durum }

    /** Misafire sunulan dosya adi (bildirim / liste icin). */
    fun sunulanAd(fid: Int): String? = synchronized(lock) { istemciler.values.firstNotNullOfOrNull { c -> c.outbox.firstOrNull { it.fid == fid }?.d?.ad } }

    fun kapat(): Unit = synchronized(lock) {
        if (kapali) return
        for (y in yuklemeler.values) y.yazici?.kapat(true)
        for (g in gonderimler.values) try { g.akis?.close() } catch (_: Exception) { }
        yuklemeler.clear(); gonderimler.clear()
        kapali = true
        bitis = Long.MIN_VALUE
        onEvent(BulutOdaOlay.Bitti)
    }

    // --- El sikisma -----------------------------------------------------------------------------------------------

    private fun merhaba(no: Long, yuk: ByteArray) {
        val o = try { PeerJson.parse(String(yuk, Charsets.UTF_8)) as? Map<*, *> } catch (_: Exception) { null } ?: return
        if (o["t"] != "merhaba") return
        val pub = (o["pub"] as? String)?.let { BulutOdaLink.b64uCoz(it) } ?: return
        if (pub.size != 65) return
        val mac = (o["mac"] as? String)?.let { BulutOdaLink.b64uCoz(it) } ?: return
        if (!BulutOdaKripto.misafirMacDogru(k, pub, mac)) return
        val (ozel, hostPub) = gecici()
        val a = try { BulutOdaKripto.anahtar(ozel, pub, k) } catch (_: Exception) { return }
        val cid = cid(pub)
        // Ayni misafir yeniden el sikisti (host / misafir yeniden baglandi): eski aktarimlar yarida kalir.
        misafirler[no]?.cid?.let { aktarimlariKes(it, t("Bağlantı koptu")) }
        istemciler[cid]?.let { c ->
            if (c.no != null && c.no != no) { aktarimlariKes(cid, t("Bağlantı koptu")); c.no = null }
        }
        misafirler[no] = Misafir(anahtar = a, cid = cid)
        val yanit = mapOf("t" to "merhaba", "pub" to BulutOdaLink.b64u(hostPub),
            "mac" to BulutOdaLink.b64u(BulutOdaKripto.hostMac(k, pub, hostPub)))
        gonder(BulutOdaRole.hostCercevesi(no, PeerJson.write(yanit).toByteArray(Charsets.UTF_8)))
        tazele()
    }

    /** Ilk sifreli mesaj: {t:"selam", ua}. Izin durumu burada belirlenir. */
    private fun selam(no: Long, ua: String?) {
        val cid = misafirler[no]?.cid ?: return
        val (ad, glif) = BulutOdaUA.tahmin(ua)
        val c = istemciler[cid]
        if (c != null) {
            val geriGeldi = c.no == null
            c.no = no
            c.ua = ua ?: c.ua
            durumYolla(cid)
            when (c.durum) {
                BulutOdaIzin.IZINLI -> { gelenYolla(cid); if (geriGeldi) onEvent(BulutOdaOlay.IstemciGeri(cid, ad, glif)) }
                BulutOdaIzin.BEKLIYOR -> if (geriGeldi) onEvent(BulutOdaOlay.IstemciYeni(cid, ad, glif))
                BulutOdaIzin.REDDEDILDI -> {}
            }
            return
        }
        if (istemciler.values.count { it.no != null } >= BulutOdaSabit.MAKS_MISAFIR) return
        istemciler[cid] = Istemci(ua, BulutOdaIzin.BEKLIYOR, no)
        durumYolla(cid)
        onEvent(BulutOdaOlay.IstemciYeni(cid, ad, glif))
    }

    /** Guvenlik ihlali: misafirin anahtari ve aktarimlari silinir; yeni el sikisma gelene dek mesajlari yok sayilir. */
    private fun guvenlikIhlali(no: Long) {
        val cid = misafirler[no]?.cid ?: return
        misafirler[no] = Misafir()
        aktarimlariKes(cid, t("Bağlantı güvenliği bozuldu"))
        val c = istemciler[cid]
        if (c != null && c.no == no) {
            c.no = null
            if (c.durum != BulutOdaIzin.REDDEDILDI) onEvent(BulutOdaOlay.IstemciGitti(cid))
        }
        tazele()
    }

    private fun ayrildi(no: Long) {
        try {
            val m = misafirler.remove(no) ?: return
            val cid = m.cid ?: return
            val c = istemciler[cid] ?: return
            if (c.no != no) return
            c.no = null
            aktarimlariKes(cid, t("Bağlantı koptu"))
            if (c.durum != BulutOdaIzin.REDDEDILDI) onEvent(BulutOdaOlay.IstemciGitti(cid))
        } finally { tazele() }
    }

    // --- Kontrol mesajlari ----------------------------------------------------------------------------------------

    private fun kontrol(no: Long, t: String, o: Map<*, *>) {
        if (t == "selam") { selam(no, o["ua"] as? String); return }
        val cid = misafirler[no]?.cid ?: return
        val c = istemciler[cid] ?: return
        if (c.no != no || c.durum != BulutOdaIzin.IZINLI) return
        val fid = (o["fid"] as? Number)?.toInt()
        when (t) {
            "teklif" -> teklif(cid, o)
            "dosya.son" -> if (fid != null) dosyaSon(cid, fid)
            "iptal" -> {
                val aid = o["aid"] as? String
                if (aid != null && teklifler[aid]?.cid == cid) {
                    onEvent(BulutOdaOlay.Iptal(aid, t("Gönderen vazgeçti")))
                    teklifKapat(aid)
                }
                if (fid != null) gonderimler[fid]?.takeIf { it.cid == cid }?.let { g ->
                    try { g.akis?.close() } catch (_: Exception) { }
                    gonderimler.remove(fid)
                    onEvent(BulutOdaOlay.Iptal("send-$cid-$fid", t("Tarayıcıda iptal edildi")))
                }
            }
            "indir" -> if (fid != null) indir(cid, fid)
            "tamam" -> {
                val ofset = (o["ofset"] as? Number)?.toLong()
                if (fid != null && ofset != null) onay(cid, fid, ofset)
            }
        }
    }

    private fun teklif(cid: String, o: Map<*, *>) {
        val aid = o["aid"] as? String ?: return
        if (aid.length !in 1..64 || teklifler.containsKey(aid)) return
        val arr = o["dosyalar"] as? List<*> ?: return
        if (arr.isEmpty() || arr.size > MAKS_DOSYA_TEKLIF) return
        val dosyalar = ArrayList<AktarFile>()
        var toplam = 0L
        for ((i, e) in arr.withIndex()) {
            val d = e as? Map<*, *>
            val ad = d?.get("ad") as? String
            val b = (d?.get("boyut") as? Number)?.toLong()
            if (d == null || ad == null || b == null || b < 0 || b > MAKS_DOSYA_BOYUT) { reddet(cid, aid); return }
            val t = toplam + b
            if (t < 0) { reddet(cid, aid); return }
            toplam = t
            dosyalar += AktarFile(
                i, AktarNames.sanitize(ad), b,
                (d["tur"] as? String)?.takeIf { it.isNotEmpty() } ?: "application/octet-stream",
                (d["degisme"] as? Number)?.toLong(),
            )
        }
        teklifler[aid] = Teklif(cid, dosyalar)
        val otomatik = otomatikKabul()
        onEvent(BulutOdaOlay.Teklif(aid, cid, dosyalar, otomatik))
        if (otomatik) karar(aid, true)
    }

    private fun reddet(cid: String, aid: String) {
        yolla(cid, mapOf("t" to "yanit", "aid" to aid, "kabul" to false, "neden" to "reddedildi"))
    }

    private fun parca(no: Long, fid: Int, ofset: Long, bayt: ByteArray) {
        val cid = misafirler[no]?.cid ?: return
        if (istemciler[cid]?.no != no) return
        val y = yuklemeler[fid] ?: return
        if (y.cid != cid) return
        try {
            if (y.yazici == null) y.yazici = Yazici(depo.partial(y.aid, y.meta), y.meta.boyut)
            val w = y.yazici ?: return
            w.yaz(ofset, bayt)
            if (w.yazilan - y.sonOnay >= BulutOdaSabit.ONAY_ARALIGI) {
                y.sonOnay = w.yazilan
                yolla(cid, mapOf("t" to "tamam", "fid" to fid, "ofset" to w.yazilan))
            }
            teklifler[y.aid]?.let { o ->
                onEvent(BulutOdaOlay.Ilerleme(y.aid, o.fids.fold(o.bitenBayt) { a, f -> a + (yuklemeler[f]?.yazici?.yazilan ?: 0L) }))
            }
        } catch (_: Exception) {
            dosyaBitti(fid, y, null)
        }
    }

    /**
     * Misafir dosyanin sonunu bildirdi. Butunluk: her parca AES-GCM ile dogrulanir, ofsetler ardisik ve boyut tam olmali
     * (ayri SHA-256 yok, bolum 16).
     */
    private fun dosyaSon(cid: String, fid: Int) {
        val y = yuklemeler[fid] ?: return
        if (y.cid != cid) return
        if (y.yazici == null) y.yazici = try { Yazici(depo.partial(y.aid, y.meta), y.meta.boyut) } catch (_: Exception) { null }
        val konum = try { y.yazici?.bitir() } catch (_: Exception) { null }
        dosyaBitti(fid, y, konum)
    }

    private fun dosyaBitti(fid: Int, y: Yukleme, konum: String?) {
        yuklemeler.remove(fid)
        val o = teklifler[y.aid] ?: return
        if (konum != null) {
            o.tamam++
            o.bitenBayt += maxOf(0L, y.meta.boyut)
            onEvent(BulutOdaOlay.DosyaBitti(y.aid, fid, konum))
            yolla(y.cid, mapOf("t" to "bitti", "fid" to fid, "sonuc" to "tamam"))
        } else {
            y.yazici?.kapat(true)
            o.hatali++
            yolla(y.cid, mapOf("t" to "bitti", "fid" to fid, "sonuc" to "hata"))
        }
        if (o.tamam + o.hatali >= o.dosyalar.size) {
            teklifler.remove(y.aid)
            unutKayit(y.aid)
            onEvent(BulutOdaOlay.TeklifBitti(y.aid, o.hatali))
        }
    }

    private fun teklifKapat(aid: String) {
        val o = teklifler.remove(aid) ?: return
        for (fid in o.fids) yuklemeler.remove(fid)?.yazici?.kapat(true)
        unutKayit(aid)
    }

    // --- Indirme (telefon -> misafir) -----------------------------------------------------------------------------

    private fun indir(cid: String, fid: Int) {
        val item = istemciler[cid]?.outbox?.firstOrNull { it.fid == fid }
        if (item == null) { yolla(cid, mapOf("t" to "iptal", "fid" to fid)); return }
        gonderimler.remove(fid)?.let { try { it.akis?.close() } catch (_: Exception) { } }
        val akis = try { item.d.ac() } catch (_: Exception) {
            yolla(cid, mapOf("t" to "iptal", "fid" to fid))
            onEvent(BulutOdaOlay.Iptal("send-$cid-$fid", t("Dosya okunamadı")))
            return
        }
        gonderimler[fid] = Gonderim(cid, item).also { it.akis = akis }
        pompala(fid)
    }

    private fun onay(cid: String, fid: Int, ofset: Long) {
        val g = gonderimler[fid] ?: return
        if (g.cid != cid) return
        g.onaylanan = maxOf(g.onaylanan, minOf(ofset, g.gonderilen))
        onEvent(BulutOdaOlay.GonderIlerleme(cid, fid, g.onaylanan))
        if (g.sonYollandi && g.onaylanan >= g.item.d.boyut) {
            gonderimler.remove(fid)
            onEvent(BulutOdaOlay.GonderBitti(cid, fid))
            return
        }
        pompala(fid)
    }

    /** Pencere dolana dek parca yollar; dosya bitince {t:"dosya.son"}. */
    private fun pompala(fid: Int) {
        val g = gonderimler[fid] ?: return
        val boyut = g.item.d.boyut
        while (g.gonderilen < boyut && g.gonderilen - g.onaylanan < BulutOdaSabit.PENCERE && kuyruk() < KUYRUK_ESIK) {
            val ins = g.akis ?: return
            val n = minOf(BulutOdaSabit.PARCA.toLong(), boyut - g.gonderilen).toInt()
            val buf = ByteArray(n)
            var off = 0
            try {
                while (off < n) { val r = ins.read(buf, off, n - off); if (r < 0) break; off += r }
            } catch (_: Exception) { off = -1 }
            if (off != n) {
                try { ins.close() } catch (_: Exception) { }
                g.akis = null
                gonderimler.remove(fid)
                yolla(g.cid, mapOf("t" to "iptal", "fid" to fid))
                onEvent(BulutOdaOlay.Iptal("send-${g.cid}-$fid", t("Dosya okunamadı")))
                return
            }
            yollaIcerik(g.cid, BulutOdaIcerik.Parca(fid.toLong(), g.gonderilen, buf))
            g.gonderilen += n
        }
        if (g.gonderilen >= boyut && !g.sonYollandi) {
            try { g.akis?.close() } catch (_: Exception) { }
            g.akis = null
            g.sonYollandi = true
            yolla(g.cid, mapOf("t" to "dosya.son", "fid" to fid))
        }
    }

    // --- Yardimcilar ----------------------------------------------------------------------------------------------

    private fun aktarimlariKes(cid: String, neden: String) {
        for ((aid, o) in teklifler.entries.toList()) if (o.cid == cid) {
            onEvent(BulutOdaOlay.Iptal(aid, neden))
            teklifKapat(aid)
        }
        for ((fid, g) in gonderimler.entries.toList()) if (g.cid == cid) {
            try { g.akis?.close() } catch (_: Exception) { }
            gonderimler.remove(fid)
            onEvent(BulutOdaOlay.Iptal("send-$cid-$fid", neden))
        }
    }

    private fun durumYolla(cid: String) {
        val c = istemciler[cid] ?: return
        val d = when (c.durum) { BulutOdaIzin.IZINLI -> "izinli"; BulutOdaIzin.REDDEDILDI -> "reddedildi"; BulutOdaIzin.BEKLIYOR -> "bekliyor" }
        yolla(cid, mapOf("t" to "durum", "durum" to d, "mac" to telefonAdi))
    }

    private fun gelenYolla(cid: String) {
        val c = istemciler[cid] ?: return
        if (c.durum != BulutOdaIzin.IZINLI) return
        val liste = c.outbox.map { f ->
            val m = hashMapOf<String, Any?>("fid" to f.fid, "ad" to f.d.ad, "boyut" to f.d.boyut, "tur" to f.d.tur)
            f.d.degisme?.let { m["degisme"] = it }
            m
        }
        yolla(cid, mapOf("t" to "gelen", "dosyalar" to liste))
    }

    private fun yolla(cid: String, o: Map<String, Any?>) {
        yollaIcerik(cid, BulutOdaIcerik.Json(PeerJson.write(o).toByteArray(Charsets.UTF_8)))
    }

    private fun yollaIcerik(cid: String, ic: BulutOdaIcerik) {
        if (kapali) return
        val no = istemciler[cid]?.no ?: return
        val m = misafirler[no] ?: return
        val a = m.anahtar ?: return
        if (m.cid != cid) return
        m.gidenSayac++
        val p = try { BulutOdaKripto.muhurle(ic.kodla(), a.hg, m.gidenSayac) } catch (_: Exception) { return }
        gonder(BulutOdaRole.hostCercevesi(no, p))
    }

    /** Son kullanma: bagli misafir varken suresiz, yoksa simdiden `ttlMs` sonra. */
    private fun tazele() {
        val bagli = istemciler.values.any { it.no != null }
        bitis = if (bagli) Long.MAX_VALUE else simdi() + ttlMs
    }
}
