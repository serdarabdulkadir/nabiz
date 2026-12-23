package com.nabiz.desktop

import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.EsKaydi
import com.nabiz.android.peer.EsKaynak
import com.nabiz.android.peer.EsListesi
import com.nabiz.android.peer.EsYukleyici
import com.nabiz.android.peer.EskiPin
import com.nabiz.android.peer.P256
import com.nabiz.android.peer.YazimPlani
import java.io.File
import java.security.PrivateKey
import java.util.Base64
import java.util.Properties
import java.util.UUID

/** Eslesmis telefon (protokol bolum 6 pin). */
data class Pin(val pub: ByteArray, val ad: String)

/**
 * Kalici kimlik (P-256 ham ozel anahtar 32 bayt), cihazId ve es listesi; veri klasorunde 0600 dosyalar (protokol bolum 4/6/26).
 * Es listesi `esler.json` + `esler.yedek.json`; `pin.properties` birincil esin aynasidir (eski surume donus).
 * Icerik gunluge yazilmaz.
 */
class Kimlik(
    private val dir: File = Platform.dataDir,
    private val tasinanIzinler: () -> Map<String, Boolean> = { genelIzinler(dir) },
    private val dosyaSil: (File) -> Boolean = { it.delete() },
) {
    private val keyFile = File(dir, "kimlik.key")
    private val pinFile = File(dir, "pin.properties")
    private val listeFile = File(dir, "esler.json")
    private val yedekFile = File(dir, "esler.yedek.json")
    private val idFile = File(dir, "cihaz-id")

    val privateKey: PrivateKey
    val publicKey: ByteArray
    val cihazId: String

    private var liste = EsListesi()

    /** Es kaydi vardi ama hicbir kopyasi okunamadi (dosyalar `.bozuk` adiyla saklandi). */
    var depoBozuk = false
        private set

    init {
        // Dosya: ham ozel anahtar (32) || X9.63 acik anahtar (65).
        val b = keyFile.takeIf { it.isFile }?.readBytes()?.takeIf { it.size == 97 && P256.isValidPoint(it.copyOfRange(32, 97)) }
        if (b != null) {
            privateKey = P256.privateKeyFromRaw(b.copyOfRange(0, 32))
            publicKey = b.copyOfRange(32, 97)
        } else {
            val (priv, pub) = P256.generate()
            Platform.writeSecret(keyFile, priv + pub)
            privateKey = P256.privateKeyFromRaw(priv)
            publicKey = pub
        }
        cihazId = idFile.takeIf { it.isFile }?.readText()?.trim()?.takeIf { it.isNotEmpty() } ?: UUID.randomUUID().toString().also {
            Platform.writeSecret(idFile, it.toByteArray())
        }
        yukle()
    }

    private fun yukle() {
        // Bos dosya = yok: silinemeyip bosaltilan kayit bozuk sayilmaz.
        fun oku(f: File): String? = if (!f.isFile || f.length() == 0L) null else try { f.readText() } catch (_: Exception) { "" }
        val a = oku(listeFile)
        val b = oku(yedekFile)
        var eski = eskiPinOku()
        val pinBozuk = eski == null && pinFile.isFile && pinFile.length() > 0L
        if (pinBozuk) {
            // Ayna duruyor ama okunamiyor: "eski surumde silindi" sayilmaz, listedeki ayna gecerli kalir.
            sakla(pinFile)
            val l = listOfNotNull(a?.let(EsListesi::coz), b?.let(EsListesi::coz)).maxByOrNull { it.nesil }
            eski = l?.aynaAnahtar?.let(l::bul)?.let { EskiPin(it.anahtar, it.ad, it.cihazId) }
        }
        val s = EsYukleyici.yukle(a, b, eski, tasinanIzinler(), System.currentTimeMillis())
        s.bozuk.forEach { sakla(if (it == EsKaynak.YEDEK) yedekFile else listeFile) }
        depoBozuk = s.bozukVeEsYok || (pinBozuk && s.liste == null)
        liste = s.liste ?: EsListesi()
        if (s.yazilmali) try { yaz(liste) } catch (_: java.io.IOException) { }
    }

    private fun eskiPinOku(): EskiPin? {
        if (!pinFile.isFile) return null
        return try {
            val p = Properties().apply { pinFile.inputStream().use { load(it) } }
            val pub = Base64.getDecoder().decode(p.getProperty("pub") ?: return null)
            if (!P256.isValidPoint(pub)) null else EskiPin(pub, p.getProperty("ad").orEmpty())
        } catch (_: Exception) { null }
    }

    private fun sakla(f: File) {
        try { Platform.writeSecret(File(dir, f.name + ".bozuk"), f.readBytes()) } catch (_: Exception) { }
    }

    private fun pinBaytlari(p: EskiPin): ByteArray {
        val props = Properties().apply {
            setProperty("pub", Base64.getEncoder().encodeToString(p.anahtar))
            setProperty("ad", p.ad)
        }
        return java.io.ByteArrayOutputStream().also { props.store(it, null) }.toByteArray()
    }

    /**
     * Sira [YazimPlani.SIRA]: once ayna, sonra liste, sonra yedek. Liste bossa ucu de silinir; silinemeyen bosaltilir.
     * Bosaltilamayan kalirsa digerleri yine islenir, sonra IOException.
     */
    private fun yaz(l: EsListesi) {
        val plan = l.yazimPlani()
        var kalan: java.io.IOException? = null
        fun koy(f: File, b: ByteArray?) {
            if (b != null) return Platform.writeSecret(f, b)
            if (!f.exists() || dosyaSil(f)) return
            try { f.writeBytes(ByteArray(0)) } catch (e: java.io.IOException) { kalan = e }
        }
        for (adim in YazimPlani.SIRA) when (adim) {
            YazimPlani.Adim.ESKI_PIN -> koy(pinFile, plan.eskiPin?.let(::pinBaytlari))
            YazimPlani.Adim.LISTE -> koy(listeFile, plan.listeMetni?.toByteArray())
            YazimPlani.Adim.YEDEK -> koy(yedekFile, plan.yedekMetni?.toByteArray())
        }
        kalan?.let { throw it }
    }

    private fun uygula(yeni: EsListesi) {
        if (yeni === liste) return
        liste = yeni
        yaz(yeni)
    }

    @Synchronized
    fun birincil(): EsKaydi? = liste.birincilKayit

    @Synchronized
    fun es(id: EsId): EsKaydi? = liste.bul(id.bayt())

    /** El sikismada taninan anahtarlar. Tek es siniri varken yalniz birincil baglanir (plan bolum 6). */
    @Synchronized
    fun kabulKumesi(): List<ByteArray> =
        if (EsListesi.enFazla <= 1) listOfNotNull(liste.birincilKayit?.anahtar) else liste.anahtarlar.take(EsListesi.enFazla)

    /** Dogrulanmis eslesme: listeye ekler (`enFazla == 1` iken eskisinin yerini alir). Liste doluysa null. */
    @Synchronized
    fun eslestir(pub: ByteArray, ad: String): EsId? {
        // Tek es: bugunku genel ayarlar tasinir; coklu: bos = protokolun yeni es varsayilani (26.4).
        val izinler = if (EsListesi.enFazla == 1) EsListesi.YENI_ES_IZINLERI + tasinanIzinler() else emptyMap()
        uygula(liste.ekle(EsKaydi(pub, ad, eklendi = System.currentTimeMillis(), izinler = izinler)) ?: return null)
        return EsId.of(pub)
    }

    /** Kayit liste, yedek ve aynadan birlikte silinir. */
    @Synchronized
    fun unut(id: EsId) = uygula(liste.unut(id.bayt()))

    /** Ilk dogrulanmis hello'da dolar; listede olmayan es eklenmez. */
    @Synchronized
    fun cihazIdSabitle(id: EsId, cihazId: String) = uygula(liste.cihazIdSabitle(id.bayt(), cihazId))

    /** Birincil es, eski tek-pin gorunumuyle. */
    fun pin(): Pin? = birincil()?.let { Pin(it.anahtar, it.ad) }

    fun savePin(pin: Pin) { eslestir(pin.pub, pin.ad) }

    @Synchronized
    fun clearPin() { liste.birincilKayit?.let { uygula(liste.unut(it.anahtar)) } }

    companion object {
        /** Bugunku genel ayarlarin es izni karsiligi (tasima kurali 1). */
        private fun genelIzinler(dir: File): Map<String, Boolean> {
            val a = Ayarlar(dir).value
            return mapOf("durum" to true, "aktar" to a.aktar, "pano" to a.ortakPano, "link" to a.linkAc)
        }
    }
}
