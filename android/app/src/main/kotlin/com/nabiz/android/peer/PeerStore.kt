package com.nabiz.android.peer

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.security.KeyStore
import java.util.Base64
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Kimlik anahtari Android Keystore'daki AES anahtariyla sarilip SharedPreferences'ta saklanir.
 * Es listesi `esler` (+ yedek) JSON'unda durur; eski `pin_*`, `last_*`, `remote_address` alanlari birincil es icin AYNI
 * commit icinde aynalanir (plan bolum 2: eski surume donulebilsin).
 */
class PeerStore internal constructor(
    private val prefs: SharedPreferences,
    /** Bugunku genel paylasim anahtarlari (ozellik adi -> acik mi). */
    private val tasinanIzinler: () -> Map<String, Boolean>,
    private val simdi: () -> Long = System::currentTimeMillis,
) : EsDeposu {
    constructor(context: Context, tasinanIzinler: () -> Map<String, Boolean>) :
        this(context.applicationContext.getSharedPreferences("nabiz_peer", Context.MODE_PRIVATE), tasinanIzinler)

    private val b64e = Base64.getEncoder()
    private val b64d = Base64.getDecoder()

    @Volatile private var liste: EsListesi = yukle()

    private val _pinned = MutableStateFlow(liste.birincilKayit?.let(::pinOf))
    val pinned: StateFlow<PinnedMac?> = _pinned.asStateFlow()
    override val eslesen: PinnedMac? get() = _pinned.value

    /** Son basarili Mac baglantisi (epoch ms); 0 = hic. */
    override var lastConnected: Long
        get() = prefs.getLong("last_connected", 0L)
        set(v) { prefs.edit().putLong("last_connected", v).apply() }

    /** Uzak adres ("host" ya da "host:port"); bos = yok. Yalniz pinli Mac icin denenir. */
    override var remoteAddress: String?
        get() = prefs.getString("remote_address", null)?.takeIf { it.isNotBlank() }
        @Synchronized set(v) {
            val yeni = v?.trim()?.takeIf { it.isNotBlank() }
            val k = liste.birincilKayit
            if (k != null) { yaz(degistir(k, k.copy(uzakAdres = yeni))); if (yeni != null) return }
            prefs.edit().apply { if (yeni == null) remove("remote_address") else putString("remote_address", yeni) }.commit()
        }

    override var lastMac: SonAdres?
        get() {
            val id = prefs.getString("last_id", null) ?: return null
            val host = prefs.getString("last_host", null) ?: return null
            val port = prefs.getInt("last_port", 0).takeIf { it in 1..65535 } ?: return null
            return SonAdres(id, host, port)
        }
        @Synchronized set(v) {
            val k = liste.birincilKayit
            // Ayna `last_id` olarak cihazId yazar; o bossa gelen id.
            prefs.edit().apply {
                if (v == null) remove("last_id").remove("last_host").remove("last_port")
                else putString("last_id", k?.cihazId ?: v.id).putString("last_host", v.host).putInt("last_port", v.port)
            }.apply()
            if (k != null && (k.sonHost != v?.host || k.sonPort != v?.port)) yaz(degistir(k, k.copy(sonHost = v?.host, sonPort = v?.port)), v?.id)
        }

    override val deviceId: String
        @Synchronized get() = prefs.getString("device_id", null)
            ?: UUID.randomUUID().toString().also { prefs.edit().putString("device_id", it).apply() }

    @Synchronized
    override fun pin(mac: PinnedMac) {
        val eski = liste.bul(mac.pub)
        val tekEs = EsListesi.enFazla == 1
        val id = mac.id.ifBlank { null }
        val kayit = EsKaydi(
            mac.pub, mac.name, cihazId = id, eklendi = simdi(),
            izinler = if (tekEs) EsListesi.YENI_ES_IZINLERI + tasinanIzinler() else emptyMap(),
            sonHost = eski?.sonHost, sonPort = eski?.sonPort,
            uzakAdres = eski?.uzakAdres ?: if (tekEs) remoteAddress else null,
        )
        var yeni = liste.ekle(kayit) ?: run {
            // Dolu: tek-es davranisinda yeni es birincilin yerini alir; coklu durumda eklenmez (arayuz 8b).
            if (!tekEs) return
            liste.birincil?.let { liste.unut(it).ekle(kayit, EsListesi.SINIR) } ?: return
        }
        // Acik bir eslesme: ayni anahtarin cihazId'si yenilenir.
        val k = yeni.bul(mac.pub)!!
        if (id != null && k.cihazId != id) yeni = yeni.kopya(yeni.esler.map { if (it === k) it.copy(cihazId = id) else it })
        yaz(yeni)
    }

    /** Birincil esi unutur: liste, yedek ve ayna birlikte (uzak adres kullanici ayaridir, kalir). */
    @Synchronized
    fun unpin() {
        val b = liste.birincil
        if (b != null) yaz(liste.unut(b))
        else prefs.edit().remove("pin_id").remove("pin_name").remove("pin_pub").remove("last_id").remove("last_host").remove("last_port").commit()
    }

    @Synchronized
    override fun cihazIdSabitle(anahtar: ByteArray, id: String) {
        val yeni = liste.cihazIdSabitle(anahtar, id)
        if (yeni !== liste) yaz(yeni)
    }

    /** Tek esli kullanimda genel anahtarlar yeter (davranis degismez); coklu durumda es kaydindaki izin de gerekir. */
    fun esIzinli(es: EsId, ozellik: String): Boolean {
        val l = liste
        if (EsListesi.enFazla == 1 && l.esler.size <= 1) return true
        return l.bul(es.bayt())?.izinli(ozellik) == true
    }

    @Synchronized
    fun birincilIzinYaz(ozellik: String, acik: Boolean) {
        val b = liste.birincil ?: return
        val yeni = liste.izinAyarla(b, ozellik, acik)
        if (yeni !== liste) yaz(yeni)
    }

    private fun pinOf(k: EsKaydi) = PinnedMac(k.cihazId.orEmpty(), k.ad, k.anahtar)

    private fun degistir(eski: EsKaydi, yeni: EsKaydi) = liste.kopya(liste.esler.map { if (it === eski) yeni else it })

    private fun eskiPin(): EskiPin? {
        val id = prefs.getString("pin_id", null) ?: return null
        val pub = prefs.getString("pin_pub", null) ?: return null
        val bayt = try { b64d.decode(pub) } catch (_: IllegalArgumentException) { return null }
        return EskiPin(bayt, prefs.getString("pin_name", "") ?: "", id)
    }

    /** Acilis: liste + yedek + eski pin ([EsYukleyici]); ayna eski surumde degismisse birincile islenir. */
    private fun yukle(): EsListesi {
        val metin = prefs.getString(ESLER, null)
        val yedek = prefs.getString(YEDEK, null)
        val eski = eskiPin()
        val s = EsYukleyici.yukle(metin, yedek, eski, EsListesi.YENI_ES_IZINLERI + tasinanIzinler(), simdi())
        if (s.bozuk.isNotEmpty()) prefs.edit().apply {
            if (EsKaynak.LISTE in s.bozuk) putString("$ESLER.bozuk", metin)
            if (EsKaynak.YEDEK in s.bozuk) putString("$YEDEK.bozuk", yedek)
        }.commit()
        var l = s.liste ?: run {
            if (!s.bozukVeEsYok && (metin != null || yedek != null)) prefs.edit().remove(ESLER).remove(YEDEK).commit()
            return EsListesi()
        }
        var yazilmali = s.yazilmali
        val k = l.birincilKayit
        if (k != null && eski != null && k.anahtariAyni(eski.anahtar)) {
            val cihazId = eski.cihazId?.ifBlank { null } ?: k.cihazId
            val son = prefs.getString("last_id", null) != null
            val g = k.copy(
                ad = eski.ad, cihazId = cihazId,
                sonHost = if (son) prefs.getString("last_host", null) else null,
                sonPort = if (son) prefs.getInt("last_port", 0).takeIf { it in 1..65535 } else null,
                uzakAdres = prefs.getString("remote_address", null)?.takeIf { it.isNotBlank() },
                // Tek esli: eski surumde degisen genel anahtarlar kayda da gecer.
                izinler = if (EsListesi.enFazla == 1 && l.esler.size == 1) k.izinler + tasinanIzinler() else k.izinler,
            )
            if (g != k) { l = l.kopya(l.esler.map { if (it === k) g else it }); yazilmali = true }
        }
        if (yazilmali) aynaliYaz(l, null)
        return l
    }

    private fun yaz(l: EsListesi, sonId: String? = null) {
        liste = l
        aynaliYaz(l, sonId)
        val p = l.birincilKayit?.let(::pinOf)
        val o = _pinned.value
        if (p == null || o == null || p.id != o.id || p.name != o.name || !p.pub.contentEquals(o.pub)) _pinned.value = p
    }

    /** Liste, yedek ve eski alanlar tek `commit()` ile. */
    private fun aynaliYaz(l: EsListesi, sonId: String?) {
        val plan = l.yazimPlani()
        val e = prefs.edit()
        val a = plan.eskiPin
        val k = l.birincilKayit
        if (a == null || k == null) {
            e.remove("pin_id").remove("pin_name").remove("pin_pub").remove("last_id").remove("last_host").remove("last_port")
        } else {
            e.putString("pin_id", a.cihazId.orEmpty()).putString("pin_name", a.ad).putString("pin_pub", b64e.encodeToString(a.anahtar))
            val lastId = k.cihazId ?: sonId ?: prefs.getString("last_id", null)
            if (k.sonHost != null && k.sonPort != null && lastId != null) {
                e.putString("last_id", lastId).putString("last_host", k.sonHost).putInt("last_port", k.sonPort)
            } else e.remove("last_id").remove("last_host").remove("last_port")
            if (k.uzakAdres != null) e.putString("remote_address", k.uzakAdres) else e.remove("remote_address")
        }
        if (plan.listeMetni == null) e.remove(ESLER).remove(YEDEK)
        else e.putString(ESLER, plan.listeMetni).putString(YEDEK, plan.yedekMetni)
        e.commit()
    }

    @Synchronized
    override fun identity(): PeerIdentity {
        val blob = prefs.getString("id_blob", null)
        if (blob != null) {
            val plain = decrypt(b64d.decode(blob))
            return PeerIdentity(P256.privateKeyFromRaw(plain.copyOfRange(0, 32)), plain.copyOfRange(32, 97))
        }
        val (priv, pub) = P256.generate()
        prefs.edit().putString("id_blob", b64e.encodeToString(encrypt(priv + pub))).apply()
        return PeerIdentity(P256.privateKeyFromRaw(priv), pub)
    }

    /** Es zamanli ilk kullanimda anahtar iki kez uretilmesin (ikincisi ilkini ezer). */
    @Synchronized
    private fun wrapKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    /** Keystore anahtariyla sarma (iv || AES-GCM). LocalSend sertifika parolasi da bunu kullanir. */
    internal fun encrypt(plain: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, wrapKey())
        return c.iv + c.doFinal(plain)
    }

    internal fun decrypt(blob: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, wrapKey(), GCMParameterSpec(128, blob, 0, 12))
        return c.doFinal(blob, 12, blob.size - 12)
    }

    private companion object {
        const val ALIAS = "nabiz_peer_wrap"
        const val ESLER = "esler"
        const val YEDEK = "esler_yedek"
    }
}
