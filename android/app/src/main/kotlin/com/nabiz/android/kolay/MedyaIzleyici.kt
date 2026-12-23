package com.nabiz.android.kolay

import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.util.Base64
import com.nabiz.android.notif.NotifListener
import com.nabiz.android.peer.PeerMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream

/**
 * Medya (bolum 18.5): MediaSessionManager ile calan oturumu izler; degisince ve calarken 5 sn'de bir `medya.durum` yollar.
 * Bildirim erisimi gerekir (`izinli`). Ana iplikte calisir. Icerik (baslik, kapak) gunluge yazilmaz.
 * Kendi paketimizin oturumu ("Mac'te caliyor", 18.7) hicbir zaman listeye girmez (dongu yasagi).
 */
class MedyaIzleyici(
    private val ctx: Context,
    private val izinli: () -> Boolean,
    private val erisim: () -> Boolean,
    private val hazir: () -> Boolean,
    private val send: (PeerMessage) -> Unit,
) {
    private val msm = ctx.getSystemService(MediaSessionManager::class.java)
    private val audio = ctx.getSystemService(AudioManager::class.java)
    private val cn = ComponentName(ctx, NotifListener::class.java)
    private val tetik = Channel<Unit>(Channel.CONFLATED)
    private var izlenen: List<MediaController> = emptyList()
    private var son: PeerMessage.MedyaDurum? = null
    private var sonHazir = false
    private var kapakAnahtar: String? = null
    private var kapakB64: String? = null

    private val cb = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) { tetik.trySend(Unit) }
        override fun onMetadataChanged(metadata: MediaMetadata?) { tetik.trySend(Unit) }
        override fun onSessionDestroyed() { tetik.trySend(Unit) }
    }

    fun start(scope: CoroutineScope) {
        scope.launch {
            while (true) {
                withTimeoutOrNull(5_000) { tetik.receive(); delay(300) }
                try { tick() } catch (e: Exception) { android.util.Log.w("NabizMedya", "medya hatasi") }
            }
        }
    }

    private fun tick() {
        val acik = izinli() && hazir()
        if (!acik) { sonHazir = false; son = null; if (izlenen.isNotEmpty()) izle(emptyList()); return }
        val aktif = oturumlar().let { l -> izle(l); sec(l) }
        val durum = aktif?.let { olustur(it) } ?: PeerMessage.MedyaDurum()
        val degisti = !sonHazir || son == null || ozetle(son!!) != ozetle(durum)
        sonHazir = true
        if (degisti || durum.caliyor) { son = durum; send(durum) }
    }

    private fun ozetle(d: PeerMessage.MedyaDurum) = listOf(d.uygulama, d.baslik, d.sanatci, d.caliyor, d.sureMs, d.kapak?.length, d.ses)

    private fun oturumlar(): List<MediaController> =
        try { msm.getActiveSessions(cn).filter { it.packageName != ctx.packageName } } catch (_: SecurityException) { emptyList() } catch (_: Exception) { emptyList() }

    /** 18.7: telefonda medya caliyor mu. Bildirim erisimi yoksa yedek: AudioManager.isMusicActive. */
    fun yerelCaliyor(): Boolean =
        if (erisim()) oturumlar().any { it.playbackState?.state.let { s -> s == PlaybackState.STATE_PLAYING || s == PlaybackState.STATE_BUFFERING } }
        else audio.isMusicActive

    private fun sesYuzde(): Int? {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return if (max <= 0) null else (audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100 + max / 2) / max
    }

    private fun izle(l: List<MediaController>) {
        val ayni = l.size == izlenen.size && l.indices.all { l[it].sessionToken == izlenen[it].sessionToken }
        if (ayni) return
        izlenen.forEach { try { it.unregisterCallback(cb) } catch (_: Exception) { } }
        l.forEach { try { it.registerCallback(cb, Handler(Looper.getMainLooper())) } catch (_: Exception) { } }
        izlenen = l
    }

    private fun sec(l: List<MediaController>): MediaController? =
        l.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING } ?: l.firstOrNull()

    private fun olustur(c: MediaController): PeerMessage.MedyaDurum {
        val md = c.metadata
        val ps = c.playbackState
        val ad = try { ctx.packageManager.getApplicationLabel(ctx.packageManager.getApplicationInfo(c.packageName, 0)).toString() } catch (_: Exception) { c.packageName }
        val baslik = md?.getString(MediaMetadata.METADATA_KEY_TITLE)
        val sanatci = md?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)
        val sure = md?.getLong(MediaMetadata.METADATA_KEY_DURATION)?.takeIf { it > 0 }
        val konum = ps?.position?.takeIf { it >= 0 }
        val anahtar = c.packageName + "|" + baslik + "|" + sanatci
        if (anahtar != kapakAnahtar) { kapakAnahtar = anahtar; kapakB64 = md?.let { kapak(it) } }
        return PeerMessage.MedyaDurum(ad, baslik, sanatci, ps?.state == PlaybackState.STATE_PLAYING, sure, konum, kapakB64, ses = sesYuzde())
    }

    /** 128 px JPEG, en cok 48 KiB (kalite dusurulur); yoksa null. */
    private fun kapak(md: MediaMetadata): String? {
        val bmp = md.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART) ?: md.getBitmap(MediaMetadata.METADATA_KEY_ART)
            ?: md.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON) ?: return null
        val oran = 128f / maxOf(bmp.width, bmp.height)
        val k = if (oran < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * oran).toInt().coerceAtLeast(1), (bmp.height * oran).toInt().coerceAtLeast(1), true) else bmp
        var q = 80
        while (q >= 30) {
            val out = ByteArrayOutputStream()
            k.compress(Bitmap.CompressFormat.JPEG, q, out)
            if (out.size() <= 48 * 1024) return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
            q -= 15
        }
        return null
    }

    /** Gelen `medya.komut`; basarisizsa hata kodu, tamamsa null. Ana iplikte cagrilir. */
    fun komut(eylem: String): String? {
        val c = sec(oturumlar())
        val islem = MedyaKomutlari.esle(eylem, c?.playbackState?.state == PlaybackState.STATE_PLAYING) ?: return "gecersiz_istek"
        when (islem) {
            MedyaIslem.SES_ARTIR -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, 0)
            MedyaIslem.SES_AZALT -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, 0)
            MedyaIslem.SESSIZ -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, 0)
            else -> {
                val tc = c?.transportControls ?: return "medya_yok"
                when (islem) {
                    MedyaIslem.OYNAT -> tc.play()
                    MedyaIslem.DURAKLAT -> tc.pause()
                    MedyaIslem.SONRAKI -> tc.skipToNext()
                    MedyaIslem.ONCEKI -> tc.skipToPrevious()
                    else -> {}
                }
            }
        }
        tetik.trySend(Unit)
        return null
    }
}
