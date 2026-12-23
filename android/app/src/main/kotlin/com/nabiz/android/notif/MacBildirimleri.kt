package com.nabiz.android.notif

import com.nabiz.android.dil.t
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.nabiz.android.MainActivity
import com.nabiz.android.R
import com.nabiz.android.alerts.AlertNotifier
import com.nabiz.android.peer.MacNotif

/** Bolum 23.1: Mac bildiriminin telefondaki karsiligi (saf, testli). */
object MacBildirimKurali {
    const val ID_TABAN = 40_000
    const val ID_ARALIK = 1_000_000

    /** Ayni `anahtar` ayni bildirim kimligine duser (ikinci gelis gunceller). */
    fun id(anahtar: String): Int = ID_TABAN + Math.floorMod(anahtar.hashCode(), ID_ARALIK)

    /** Uygulama basina grup; ozet kimligi de gruptan. */
    fun grup(paket: String): String = "mac.$paket"
    fun ozetId(paket: String): Int = ID_TABAN - 1 - Math.floorMod(paket.hashCode(), 30_000)

    /** Baslik satiri: uygulama adi; govde: baslik / alt / metin. Hepsi bossa null (gosterilmez). */
    fun icerik(m: MacNotif): Pair<String, String>? {
        val parcalar = listOfNotNull(m.baslik, m.alt, m.metin).map { it.trim() }.filter { it.isNotEmpty() }
        if (parcalar.isEmpty()) return null
        val uyg = m.uygulama.ifBlank { "Mac" }
        return uyg to parcalar.joinToString(" · ")
    }
}

object MacBildirimleri {
    const val CHANNEL = "mac_bildirimleri"

    private fun kanal(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Mac bildirimleri"), NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = t("Mac'te gelen bildirimler (Mac ayarı açıkken)")
        })
    }

    fun goster(ctx: Context, m: MacNotif) {
        val (uyg, govde) = MacBildirimKurali.icerik(m) ?: return
        kanal(ctx)
        val pi = PendingIntent.getActivity(
            ctx, 41,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP).putExtra(AlertNotifier.EXTRA_TAB, 1),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val grup = MacBildirimKurali.grup(m.paket)
        val baslik = m.baslik?.takeIf { it.isNotBlank() }
        val metin = listOfNotNull(m.alt, m.metin).map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
        val n = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setSubText(uyg)
            .setContentTitle(baslik ?: uyg)
            .setContentText(if (baslik != null) metin.ifEmpty { null } else govde)
            .setStyle(NotificationCompat.BigTextStyle().bigText(if (baslik != null) metin else govde))
            .setWhen(m.zaman * 1000).setShowWhen(true)
            .setGroup(grup)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .build()
        val ozet = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setSubText(uyg)
            .setContentTitle(uyg)
            .setGroup(grup).setGroupSummary(true)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        try {
            val nmc = NotificationManagerCompat.from(ctx)
            nmc.notify(MacBildirimKurali.id(m.anahtar), n)
            nmc.notify(MacBildirimKurali.ozetId(m.paket), ozet)
        } catch (_: SecurityException) { }
    }
}
