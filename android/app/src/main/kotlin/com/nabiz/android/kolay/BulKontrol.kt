package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.core.app.NotificationCompat
import com.nabiz.android.R
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Telefonu bul (bolum 18.4): alarm akisiyla calar (sessiz modda da), alarm sesi gecici en yuksege cikar ve geri alinir,
 * fener yanip soner, tam ekran bildirim + Durdur. Tum cagrilar ana iplikte.
 */
class BulKontrol(private val ctx: Context, private val onStopped: (yerel: Boolean) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val audio = ctx.getSystemService(AudioManager::class.java)
    private val _aktif = MutableStateFlow(false)
    val aktif: StateFlow<Boolean> = _aktif.asStateFlow()

    private var player: MediaPlayer? = null
    private var eskiSes: Int? = null
    private var torchId: String? = null
    private var torchOn = false
    private val stopTask = Runnable { dur(true) }
    private val blink = object : Runnable {
        override fun run() {
            val id = torchId ?: return
            torchOn = !torchOn
            try { ctx.getSystemService(CameraManager::class.java).setTorchMode(id, torchOn) } catch (_: Exception) { torchId = null; return }
            main.postDelayed(this, 400)
        }
    }

    fun basla(sureSn: Int) {
        main.removeCallbacks(stopTask)
        main.postDelayed(stopTask, sureSn * 1000L)
        if (_aktif.value) return
        _aktif.value = true
        ensureChannel()
        try {
            val nm = ctx.getSystemService(NotificationManager::class.java)
            nm.notify(ID, bildirim())
        } catch (_: SecurityException) { }
        // Alarm akisi sesi gecici en yuksege.
        try {
            eskiSes = audio.getStreamVolume(AudioManager.STREAM_ALARM)
            audio.setStreamVolume(AudioManager.STREAM_ALARM, audio.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        } catch (_: Exception) { }
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM) ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            player = MediaPlayer().apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                setDataSource(ctx, uri)
                isLooping = true
                prepare(); start()
            }
        } catch (e: Exception) { android.util.Log.w("NabizBul", "alarm calinamadi") }
        try {
            @Suppress("DEPRECATION")
            ctx.getSystemService(Vibrator::class.java)?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 600, 400), 0), AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
        } catch (_: Exception) { }
        try {
            val cm = ctx.getSystemService(CameraManager::class.java)
            torchId = cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }
            if (torchId != null) main.post(blink)
        } catch (_: Exception) { torchId = null }
    }

    /** `yerel`: kullanici / sure dolumu (Mac'e `bul.dur` gider); Mac'ten gelen durdurmada false. */
    fun dur(yerel: Boolean) {
        main.removeCallbacks(stopTask)
        if (!_aktif.value) return
        _aktif.value = false
        main.removeCallbacks(blink)
        torchId?.let { try { ctx.getSystemService(CameraManager::class.java).setTorchMode(it, false) } catch (_: Exception) { } }
        torchId = null; torchOn = false
        try { player?.stop() } catch (_: Exception) { }
        try { player?.release() } catch (_: Exception) { }
        player = null
        eskiSes?.let { try { audio.setStreamVolume(AudioManager.STREAM_ALARM, it, 0) } catch (_: Exception) { } }
        eskiSes = null
        try { ctx.getSystemService(Vibrator::class.java)?.cancel() } catch (_: Exception) { }
        ctx.getSystemService(NotificationManager::class.java).cancel(ID)
        onStopped(yerel)
    }

    private fun ensureChannel() {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Telefonu bul"), NotificationManager.IMPORTANCE_HIGH).apply {
            description = t("Mac telefonunu ararken")
            setSound(null, null)
        })
    }

    private fun bildirim(): Notification {
        val full = PendingIntent.getActivity(
            ctx, 1, Intent(ctx, BulActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val durdur = PendingIntent.getBroadcast(
            ctx, 2, Intent(ctx, KolayActionReceiver::class.java).setAction(ACTION_DUR),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val b = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setContentTitle(t("Mac telefonunu arıyor"))
            .setContentText(t("Durdurmak için dokun"))
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setOngoing(true)
            .setContentIntent(full)
            .addAction(R.drawable.ic_stat_nabiz, t("Durdur"), durdur)
        // Play surumunde USE_FULL_SCREEN_INTENT yok: kilit ekraninda tam ekran acilmaz, yalniz yuksek oncelikli bildirim.
        if (com.nabiz.android.Surum.tamEkranBulVar) b.setFullScreenIntent(full, true)
        return b.build()
    }

    companion object {
        const val CHANNEL = "telefonu_bul"
        const val ID = 7300
        const val ACTION_DUR = "com.nabiz.android.BUL_DUR"
    }
}
