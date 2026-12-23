package com.nabiz.android.kolay

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.MediaMetadata
import android.media.VolumeProvider
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.nabiz.android.MainActivity
import com.nabiz.android.R
import com.nabiz.android.dil.t
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.PeerMessage

/**
 * Akilli medya tuslari (docs/protokol.md 18.7), telefon tarafi: Mac calarken (ya da az once calmisken) bir MediaSession
 * ve "Mac'te çalıyor" MediaStyle bildirimi acar; tuslar `medya.komut` olarak Mac'e gider. Ana iplikte calisir.
 * Gelen `medya.komut` buraya ugramaz (dongu yasagi). Karar kurallari: [AkilliMedya].
 */
class MacOturumu(
    context: Context,
    private val acik: () -> Boolean,
    private val bagli: (EsId) -> Boolean,
    private val yerelCaliyor: () -> Boolean,
    private val komut: (EsId, String) -> Unit,
) {
    /** Tuslarin gittigi es: medya durumu izlenen Mac. */
    private var es: EsId? = null
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val nm = app.getSystemService(NotificationManager::class.java)
    private var mac: KarsiMedya? = null
    private var ses: Int? = null
    private var sessiz = false
    private var oturum: MediaSession? = null
    private var uzakSes: VolumeProvider? = null
    private var gosterilen: MedyaHedef = MedyaHedef.YEREL

    /** Mac haberi varken saniyede bir: bayatlik, 60 sn hakki, baglanti, ayar ve telefonda baslayan medya. */
    private val nabiz = Runnable { guncelle() }

    fun durum(kaynak: EsId, m: PeerMessage.MedyaDurum) {
        if (kaynak != es) {
            // Izlenen Mac surerken baska esin calmayan haberi onu ezmez.
            if (es?.let(bagli) == true && mac != null && !m.caliyor) return
            es = kaynak; mac = null; ses = null
        }
        mac = AkilliMedya.haber(mac, m.caliyor, SystemClock.elapsedRealtime())
        m.ses?.let { ses = it.coerceIn(0, 100) }
        sessiz = m.sessiz == true
        guncelle()
    }

    fun tus(eylem: String) {
        guncelle()
        if (gosterilen != MedyaHedef.YEREL) yolla(eylem)
    }

    private fun guncelle() {
        main.removeCallbacks(nabiz)
        val simdi = SystemClock.elapsedRealtime()
        val ayarAcik = acik()
        val bag = es?.let(bagli) == true
        var k = mac
        val calan = k != null && ayarAcik && bag && try { yerelCaliyor() } catch (_: Exception) { false }
        if (k != null) k = AkilliMedya.yerel(k, calan)
        val hedef = AkilliMedya.karar(ayarAcik, bag, calan, k, simdi)
        mac = k?.takeUnless { !ayarAcik || !bag || AkilliMedya.bitti(it, simdi) }
        try { uygula(hedef) } catch (_: Exception) { android.util.Log.w("NabizMedya", "mac oturumu hatasi") }
        if (mac != null) main.postDelayed(nabiz, 1_000)
    }

    private fun uygula(hedef: MedyaHedef) {
        if (hedef == MedyaHedef.YEREL) { birak(); return }
        val yeni = oturum == null
        val s = oturum ?: MediaSession(app, "NabizMac").also { it.setCallback(geriCagri, main); oturum = it }
        val caliyor = hedef == MedyaHedef.KARSI
        val degisti = yeni || hedef != gosterilen
        if (caliyor) {
            val seviye = if (sessiz) 0 else ses ?: 50
            val p = uzakSes
            if (p == null) s.setPlaybackToRemote(sesSaglayici(seviye).also { uzakSes = it })
            else if (p.currentVolume != seviye) p.currentVolume = seviye
        } else if (degisti) {
            // Kural 3: ses tuslari telefonda kalir.
            uzakSes = null
            s.setPlaybackToLocal(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
        }
        if (!degisti) return
        gosterilen = hedef
        val baslik = if (caliyor) t("Mac'te çalıyor") else t("Mac'te duraklatıldı")
        s.setMetadata(MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE, baslik).build())
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS,
                )
                .setState(if (caliyor) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED, PlaybackState.PLAYBACK_POSITION_UNKNOWN, if (caliyor) 1f else 0f)
                .build(),
        )
        s.isActive = true
        bildir(s, baslik, caliyor)
    }

    private fun sesSaglayici(seviye: Int) = object : VolumeProvider(VOLUME_CONTROL_RELATIVE, 100, seviye) {
        override fun onAdjustVolume(direction: Int) { AkilliMedya.sesEylemi(direction, sessiz)?.let(::yolla) }
    }

    private val geriCagri = object : MediaSession.Callback() {
        override fun onPlay() = yolla("oynat")
        override fun onPause() = yolla("duraklat")
        override fun onSkipToNext() = yolla("sonraki")
        override fun onSkipToPrevious() = yolla("onceki")
    }

    private fun yolla(eylem: String) { es?.let { komut(it, eylem) } }

    private fun birak() {
        val s = oturum ?: return
        oturum = null; uzakSes = null; gosterilen = MedyaHedef.YEREL
        nm.cancel(NOTIF_ID)
        s.isActive = false
        s.release()
    }

    private fun bildir(s: MediaSession, baslik: String, caliyor: Boolean) {
        nm.createNotificationChannel(
            NotificationChannel(CH, t("Mac'te çalıyor"), NotificationManager.IMPORTANCE_LOW).apply { setSound(null, null); setShowBadge(false) },
        )
        val ac = PendingIntent.getActivity(app, 4, Intent(app, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val b = Notification.Builder(app, CH)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setContentTitle(baslik)
            .setContentIntent(ac)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(dugme(1, android.R.drawable.ic_media_previous, t("Önceki parça"), "onceki"))
            .addAction(
                dugme(2, if (caliyor) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play, t("Oynat ya da duraklat"), if (caliyor) "duraklat" else "oynat"),
            )
            .addAction(dugme(3, android.R.drawable.ic_media_next, t("Sonraki parça"), "sonraki"))
            .setStyle(Notification.MediaStyle().setMediaSession(s.sessionToken).setShowActionsInCompactView(0, 1, 2))
        try { nm.notify(NOTIF_ID, b.build()) } catch (_: SecurityException) { }
    }

    private fun dugme(istek: Int, ikon: Int, ad: String, eylem: String): Notification.Action {
        val i = Intent(app, KolayActionReceiver::class.java).setAction(ACTION_TUS).putExtra(EK_EYLEM, eylem)
        val pi = PendingIntent.getBroadcast(app, 7340 + istek, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Action.Builder(Icon.createWithResource(app, ikon), ad, pi).build()
    }

    companion object {
        const val ACTION_TUS = "com.nabiz.android.MAC_MEDYA_TUSU"
        const val EK_EYLEM = "eylem"
        const val CH = "mac_caliyor"
        const val NOTIF_ID = 7312
    }
}
