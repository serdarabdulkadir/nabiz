package com.nabiz.android.phone

import com.nabiz.android.dil.t
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.TelCmd
import com.nabiz.android.peer.TelCmdResult
import com.nabiz.android.peer.TelState

/**
 * Telefon kontrolu (docs/protokol.md bolum 21): Mac'ten kilitle / uyandir / zil modu; `tel.state` oturumda ve degisince.
 * `kilitIzni`: Ayarlar > Mac ile paylas > "Mac telefonu kilitleyebilsin" anahtari.
 */
class TelKontrol(context: Context, private val kilitIzni: () -> Boolean, private val send: (PeerMessage) -> Unit) {
    private val app = context.applicationContext
    private val dpm = app.getSystemService(DevicePolicyManager::class.java)
    private val pm = app.getSystemService(PowerManager::class.java)
    private val km = app.getSystemService(KeyguardManager::class.java)
    private val audio = app.getSystemService(AudioManager::class.java)
    private val nm = app.getSystemService(NotificationManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var last: TelState? = null
    private var receiver: BroadcastReceiver? = null

    fun state() = TelState(
        kilitli = km?.isKeyguardLocked == true,
        ekranAcik = pm?.isInteractive == true,
        zilModu = TelKontrolRules.zilModuAdi(audio?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL),
    )

    /** `zorla`: oturum kurulurken degismemis olsa da yolla. Degisim yoksa tekrar gonderilmez. */
    fun publish(zorla: Boolean = false) {
        val s = state()
        if (!zorla && s == last) return
        last = s
        send(s)
    }

    fun start() {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, i: Intent?) {
                publish()
                // Ekran kapaninca kilit biraz gec oturur: bir kez daha oku.
                if (i?.action == Intent.ACTION_SCREEN_OFF) main.postDelayed({ publish() }, 1500)
            }
        }
        val f = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_SCREEN_OFF); addAction(Intent.ACTION_USER_PRESENT)
            addAction(AudioManager.RINGER_MODE_CHANGED_ACTION)
        }
        ContextCompat.registerReceiver(app, r, f, ContextCompat.RECEIVER_NOT_EXPORTED)
        receiver = r
    }

    fun stop() {
        receiver?.let { try { app.unregisterReceiver(it) } catch (_: Exception) { } }
        receiver = null
    }

    fun handle(m: TelCmd): TelCmdResult {
        val sonuc = try { uygula(m.eylem) } catch (_: SecurityException) { "izin_yok" } catch (_: Exception) { "hata" }
        if (sonuc == "izin_yok" && m.eylem == "sessiz") openPolicyAccess()
        main.postDelayed({ publish() }, 400)
        return TelCmdResult(m.eylem, sonuc, m.id)
    }

    private fun uygula(eylem: String): String {
        if (eylem !in TelKontrolRules.EYLEMLER) return "hata"
        return when (eylem) {
            "kilitle" -> {
                TelKontrolRules.kilitIzniSonucu(kilitIzni(), adminActive(app))?.let { return it }
                dpm.lockNow()
                "tamam"
            }
            "uyandir" -> {
                @Suppress("DEPRECATION")
                val wl = pm.newWakeLock(PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP, "nabiz:uyandir")
                wl.acquire(3000L)
                "tamam"
            }
            else -> {
                TelKontrolRules.zilIzniSonucu(eylem, nm?.isNotificationPolicyAccessGranted == true)?.let { return it }
                audio.ringerMode = TelKontrolRules.ringerModu(eylem) ?: return "hata"
                "tamam"
            }
        }
    }

    /** Sessiz mod icin Rahatsiz Etme erisimi ekranina yonlendirir (arka planda baslatma sistem tarafindan engellenebilir). */
    private fun openPolicyAccess() {
        try { app.startActivity(policyAccessIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) { }
    }

    companion object {
        fun component(ctx: Context) = ComponentName(ctx, NabizAdminReceiver::class.java)

        fun adminActive(ctx: Context): Boolean =
            ctx.getSystemService(DevicePolicyManager::class.java)?.isAdminActive(component(ctx)) == true

        fun adminIntent(ctx: Context): Intent = Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, component(ctx))
            .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, t("Mac, Nabız ile telefonunun ekranını kilitleyebilir. Başka bir şey yapamaz."))

        fun removeAdmin(ctx: Context) {
            try { ctx.getSystemService(DevicePolicyManager::class.java)?.removeActiveAdmin(component(ctx)) } catch (_: Exception) { }
        }

        fun policyAccessIntent() = Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)

        fun policyAccessGranted(ctx: Context) = ctx.getSystemService(NotificationManager::class.java)?.isNotificationPolicyAccessGranted == true

        /** Smart Lock / Guvenilir cihazlar icin genel bir Intent yok: Guvenlik ayarlari acilir (orada "Smart Lock"). */
        fun smartLockIntent() = Intent(Settings.ACTION_SECURITY_SETTINGS)
    }
}
