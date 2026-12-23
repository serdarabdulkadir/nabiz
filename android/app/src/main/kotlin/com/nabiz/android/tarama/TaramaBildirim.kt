package com.nabiz.android.tarama

import com.nabiz.android.dil.t
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.nabiz.android.R

/** Bolum 22.2 `tara.iste`: "Mac belge taraması istiyor · Tara" bildirimi; dokununca tarayici acilir. */
object TaramaBildirim {
    const val CHANNEL = "mac_tara"
    const val NOTIF_ID = 7320

    fun goster(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Mac'ten tarama istekleri"), NotificationManager.IMPORTANCE_HIGH))
        }
        val pi = PendingIntent.getActivity(ctx, 20, TaramaActivity.intent(ctx, istek = true), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val b = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_nabiz)
            .setContentTitle(t("Mac belge taraması istiyor"))
            .setContentText(t("Tara'ya dokunun; belge PDF olarak Mac'e gider"))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setTimeoutAfter(5 * 60_000L)
            .setContentIntent(pi)
            .addAction(R.drawable.ic_act_tara, t("Tara"), pi)
        try { NotificationManagerCompat.from(ctx).notify(NOTIF_ID, b.build()) } catch (_: SecurityException) { }
    }
}
