package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.nabiz.android.R
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.NabizClient
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.phone.PhoneFeatures
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Gunluk kolayliklar (docs/protokol.md bolum 18): ortak pano, link, ekran goruntusu, telefonu bul, medya.
 * Hicbir pano/link/medya icerigi diske yazilmaz ya da gunluge basilmaz (18.6).
 */
class KolayManager(
    context: Context,
    private val client: NabizClient,
    private val phone: PhoneFeatures,
    val ayar: KolaySettings,
    private val aktar: () -> AktarManager,
) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val clip = app.getSystemService(ClipboardManager::class.java)
    private val started = AtomicBoolean(false)

    /** Uygulama on planda mi (MainActivity). Link dogrudan acilir; pano dinlenir. */
    @Volatile var onPlanda = false
        private set
    /** En son yazilan ya da gonderilen panonun SHA-256 ozeti (geri yollamayi onler). */
    @Volatile private var sonOzet: String? = null

    /** "Telefonu bul" isteyen es: yerel susturma ona bildirilir. */
    @Volatile private var bulEs: EsId? = null
    val bul = BulKontrol(app) { yerel -> if (yerel) bulEs?.let { client.send(it, PeerMessage.BulDur()) } }
    private val medya = MedyaIzleyici(
        app,
        izinli = { ayar.medya.value && phone.share.flags.value.bildirimler && phone.notifs.accessGranted() },
        erisim = { phone.notifs.accessGranted() },
        hazir = { hedefler("medya").isNotEmpty() },
        send = { m -> hedefler("medya").forEach { client.send(it, m) } },
    )
    /** 18.7: Mac calarken telefonun medya / ses tuslari. Ana iplikte calisir. */
    private val macOturumu = MacOturumu(
        app,
        acik = { ayar.medyaTus.value },
        bagli = client::hazirMi,
        yerelCaliyor = { medya.yerelCaliyor() },
        komut = { es, eylem -> client.send(es, PeerMessage.MedyaKomut(eylem)) },
    )

    /** "Mac'te caliyor" bildirimindeki dugmeler. */
    fun macMedyaTusu(eylem: String) = macOturumu.tus(eylem)
    private var ekran: EkranGozlemci? = null

    private val panoDinleyici = ClipboardManager.OnPrimaryClipChangedListener { if (ayar.pano.value && onPlanda) panoGonder() }

    /** Servis acilirken: gelen mesaj yoneticisi baglanir, medya izleyici ve ekran gozlemcisi baslar (ana iplik kapsami). */
    fun start(scope: CoroutineScope) {
        phone.kolay = ::handle
        if (!started.compareAndSet(false, true)) return
        medya.start(scope)
        scope.launch {
            ayar.ekranGonder.collectLatest { on ->
                ekran?.kapat(); ekran = null
                if (on) ekran = EkranGozlemci(app, CoroutineScope(Dispatchers.IO), ::ekranGonder).also { it.ac() }
            }
        }
    }

    private fun ekranGonder(uri: Uri) {
        // Otomatik ekran goruntusu yalniz birincil ese.
        val es = client.birincil ?: return
        if (!ayar.ekranGonder.value || !client.hazirMi(es) || !client.izinli(es, "ekran")) return
        aktar().send(es, listOf(uri), oto = "ekran")
    }

    // --- Ortak pano (18.1) ---------------------------------------------------------------------------------------

    /** MainActivity on plan/arka plan gecisi: on plandayken pano degisimi dinlenir. */
    fun onPlanda(on: Boolean) {
        if (on == onPlanda) return
        onPlanda = on
        try { if (on) clip.addPrimaryClipChangedListener(panoDinleyici) else clip.removePrimaryClipChangedListener(panoDinleyici) } catch (_: Exception) { }
    }

    enum class PanoSonuc { GONDERILDI, KAPALI, HASSAS, BOS, BUYUK, AYNI, BAGLI_DEGIL }

    /** Hazir ve `ozellik` izni olan esler. */
    private fun hedefler(ozellik: String) = client.hazirEsler().filter { client.izinli(it, ozellik) }

    /** Panoyu oku ve eslere yolla. Pencere odagi olan bir etkinlikten (ya da on plandaki dinleyiciden), ana iplikte cagrilir. */
    fun panoGonder(): PanoSonuc {
        if (client.hazirEsler().isEmpty()) return PanoSonuc.BAGLI_DEGIL
        val eslar = hedefler("pano")
        val acik = ayar.pano.value && eslar.isNotEmpty()
        val c = try { clip.primaryClip } catch (_: Exception) { null } ?: return PanoSonuc.BOS
        if (c.itemCount == 0) return PanoSonuc.BOS
        val hassas = c.description.extras?.getBoolean(EXTRA_IS_SENSITIVE, false) == true
        val item = c.getItemAt(0)
        val ts = System.currentTimeMillis()
        if (c.description.hasMimeType("image/*") && item.uri != null) {
            val ham = try { resimOku(item.uri) } catch (_: Exception) { null }
            val k = PanoKurallari.resimKarar(acik, hassas, ham?.size ?: 0)
            if (k != PanoKurallari.Karar.GONDER) return sonuc(k)
            val oz = PanoKurallari.ozet(ham!!)
            if (oz == sonOzet) return PanoSonuc.AYNI
            sonOzet = oz
            val resim = PeerMessage.Pano("resim", resim = Base64.encodeToString(ham, Base64.NO_WRAP), ts = ts)
            eslar.forEach { client.send(it, resim) }
            return PanoSonuc.GONDERILDI
        }
        val metin = item.text?.toString()
        val k = PanoKurallari.metinKarar(acik, hassas, metin, sonOzet)
        if (k != PanoKurallari.Karar.GONDER) return sonuc(k)
        sonOzet = PanoKurallari.ozet(metin!!.toByteArray(Charsets.UTF_8))
        val yuk = PeerMessage.Pano("metin", metin = metin, ts = ts)
        eslar.forEach { client.send(it, yuk) }
        return PanoSonuc.GONDERILDI
    }

    private fun sonuc(k: PanoKurallari.Karar) = when (k) {
        PanoKurallari.Karar.GONDER -> PanoSonuc.GONDERILDI
        PanoKurallari.Karar.KAPALI -> PanoSonuc.KAPALI
        PanoKurallari.Karar.HASSAS -> PanoSonuc.HASSAS
        PanoKurallari.Karar.BOS -> PanoSonuc.BOS
        PanoKurallari.Karar.BUYUK -> PanoSonuc.BUYUK
        PanoKurallari.Karar.AYNI -> PanoSonuc.AYNI
    }

    /** Pano resmi: PNG ise ham bayt, degilse PNG'ye cevrilir. Sinirdan buyukse sinir+1 uzunlukta doner (karar BUYUK olsun). */
    private fun resimOku(uri: Uri): ByteArray? {
        val ham = app.contentResolver.openInputStream(uri)?.use { it.readNBytesCompat(PanoKurallari.MAX_RESIM_BAYT * 4) } ?: return null
        val png = ham.size > 8 && ham[0] == 0x89.toByte() && ham[1] == 'P'.code.toByte()
        if (png) return ham
        val bmp = BitmapFactory.decodeByteArray(ham, 0, ham.size) ?: return null
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    private fun java.io.InputStream.readNBytesCompat(max: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        while (out.size() < max) {
            val n = read(buf, 0, minOf(buf.size, max - out.size()))
            if (n < 0) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private fun panoYaz(m: PeerMessage.Pano): PeerMessage? {
        when (m.tur) {
            "metin" -> {
                val t = m.metin ?: return PeerMessage.Err("gecersiz_istek", "metin", m.id)
                val b = t.toByteArray(Charsets.UTF_8)
                if (b.size > PanoKurallari.MAX_METIN_BAYT) return PeerMessage.Err("gecersiz_istek", "cok_buyuk", m.id)
                sonOzet = PanoKurallari.ozet(b)
                main.post { try { clip.setPrimaryClip(ClipData.newPlainText("Nabız", t)) } catch (_: Exception) { } }
            }
            "resim" -> {
                val b = try { Base64.decode(m.resim ?: return PeerMessage.Err("gecersiz_istek", "resim", m.id), Base64.DEFAULT) } catch (_: Exception) { return PeerMessage.Err("gecersiz_istek", "resim", m.id) }
                if (b.size > PanoKurallari.MAX_RESIM_BAYT) return PeerMessage.Err("gecersiz_istek", "cok_buyuk", m.id)
                sonOzet = PanoKurallari.ozet(b)
                PanoProvider.veri = b
                main.post { try { clip.setPrimaryClip(ClipData.newUri(app.contentResolver, "Nabız", PanoProvider.uri)) } catch (_: Exception) { } }
            }
            else -> return PeerMessage.Err("gecersiz_istek", "tur", m.id)
        }
        bildir(CH_PANO, t("Mac'ten pano"), null, NOTIF_PANO, null, 2000)
        return null
    }

    // --- Link (18.2) ---------------------------------------------------------------------------------------------

    /** Telefondan secili Mac'e: URL ayiklanir; URL yoksa metin pano olarak gider. false = baglanti yok / kapali. */
    fun macteAc(es: EsId?, metin: String): Boolean {
        if (es == null || !client.hazirMi(es)) return false
        val url = UrlKurallari.ayikla(metin)
        if (url != null) { client.send(es, PeerMessage.LinkAc(url)); return true }
        if (!ayar.pano.value || !client.izinli(es, "pano") || metin.isEmpty() || metin.toByteArray(Charsets.UTF_8).size > PanoKurallari.MAX_METIN_BAYT) return false
        client.send(es, PeerMessage.Pano("metin", metin = metin, ts = System.currentTimeMillis()))
        return true
    }

    private fun linkAc(url: String) {
        val view = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (onPlanda) {
            main.post { try { app.startActivity(view) } catch (_: Exception) { } }
            return
        }
        val pi = PendingIntent.getActivity(app, 3, view, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val host = try { Uri.parse(url).host } catch (_: Exception) { null }
        bildir(CH_LINK, t("Mac'ten link"), host, NOTIF_LINK, pi, null)
    }

    // --- Gelen mesajlar ------------------------------------------------------------------------------------------

    private fun kapali(id: Long?) = listOf<PeerMessage>(PeerMessage.Err("kapali", "", id))

    /** PhoneHost.handle'a baglanir (baglanti kilit disinda cagirir); yanit yalniz isteyene. */
    @Suppress("RedundantSuspendModifier")
    suspend fun handle(es: EsId, m: PeerMessage): List<PeerMessage> = when (m) {
        is PeerMessage.Pano -> if (!ayar.pano.value || !client.izinli(es, "pano")) kapali(m.id) else listOfNotNull(panoYaz(m))
        is PeerMessage.LinkAc -> when {
            !ayar.linkAc.value || !client.izinli(es, "link") -> kapali(m.id)
            !UrlKurallari.gecerli(m.url) -> listOf(PeerMessage.Err("gecersiz_istek", "url", m.id))
            else -> { linkAc(m.url); emptyList() }
        }
        is PeerMessage.Bul -> if (!ayar.bul.value || !client.izinli(es, "bul")) kapali(m.id) else { bulEs = es; val s = BulKurallari.sure(m.sure); main.post { bul.basla(s) }; emptyList() }
        is PeerMessage.BulDur -> { main.post { bul.dur(false) }; emptyList() }
        is PeerMessage.MedyaKomut -> when {
            !ayar.medya.value || !client.izinli(es, "medya") -> kapali(m.id)
            !(phone.share.flags.value.bildirimler && phone.notifs.accessGranted()) -> listOf(PeerMessage.Err("izin_yok", "bildirimler", m.id))
            else -> {
                val hata = withContext(Dispatchers.Main) { medya.komut(m.eylem) }
                if (hata == null) emptyList() else listOf(PeerMessage.Err(hata, "medya", m.id))
            }
        }
        is PeerMessage.MedyaDurum -> { if (client.izinli(es, "medya")) main.post { macOturumu.durum(es, m) }; emptyList() }
        else -> emptyList()
    }

    // --- Bildirim ------------------------------------------------------------------------------------------------

    private fun bildir(kanal: String, baslik: String, metin: String?, id: Int, pi: PendingIntent?, zamanAsimiMs: Long?) {
        val nm = app.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(kanal) == null) {
            val (ad, onem) = if (kanal == CH_LINK) t("Mac'ten linkler") to NotificationManager.IMPORTANCE_DEFAULT else t("Mac'ten pano") to NotificationManager.IMPORTANCE_LOW
            nm.createNotificationChannel(NotificationChannel(kanal, ad, onem).apply { if (kanal == CH_PANO) { setSound(null, null); setShowBadge(false) } })
        }
        val b = NotificationCompat.Builder(app, kanal)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setContentTitle(baslik)
            .setAutoCancel(true)
        if (metin != null) b.setContentText(metin)
        if (pi != null) { b.setContentIntent(pi); b.addAction(R.drawable.ic_stat_nabiz, t("Aç"), pi) }
        if (zamanAsimiMs != null) { b.setTimeoutAfter(zamanAsimiMs); b.setSilent(true) }
        try { NotificationManagerCompat.from(app).notify(id, b.build()) } catch (_: SecurityException) { }
    }

    companion object {
        /** ClipDescription.EXTRA_IS_SENSITIVE (Android 13+); sabit dize, eski surumde yok sayilir. */
        const val EXTRA_IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"
        const val CH_PANO = "mac_pano"
        const val CH_LINK = "mac_link"
        const val NOTIF_PANO = 7310
        const val NOTIF_LINK = 7311
    }
}
