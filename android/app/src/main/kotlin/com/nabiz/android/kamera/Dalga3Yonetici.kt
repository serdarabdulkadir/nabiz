package com.nabiz.android.kamera

import com.nabiz.android.dil.t
import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.nabiz.android.NabizApp
import com.nabiz.android.R
import com.nabiz.android.peer.Dalga3Message
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.EsMesaj
import com.nabiz.android.peer.KameraAc
import com.nabiz.android.peer.KameraAyar
import com.nabiz.android.peer.KameraDurum
import com.nabiz.android.peer.KameraFoto
import com.nabiz.android.peer.KameraKapat
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.TaraIste
import com.nabiz.android.tarama.TaramaBildirim
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** Bolum 22: Mac'ten gelen kamera ve tarama isteklerini isler (NabizService kapsaminda calisir). */
class Dalga3Yonetici(private val app: NabizApp) {
    /** Izin istemi sonrasi baslatilacak son `kamera.ac` (isteyen esle). */
    @Volatile var bekleyenAc: EsMesaj<KameraAc>? = null
    /** Son `tara.iste` yollayan es: taranan belge ona gider. */
    @Volatile var taraEs: EsId? = null

    fun start(scope: CoroutineScope) {
        scope.launch { app.client.dalga3.collect { handle(it.es, it.mesaj) } }
        // Kontrol oturumu dusunce kamera kapanir (bolum 22.1).
        scope.launch {
            app.client.state.collect { if (KameraService.calisiyor && KameraService.es?.let(app.client::hazirMi) != true) KameraService.durdur(app, bildir = false) }
        }
    }

    private fun handle(es: EsId, m: Dalga3Message) {
        // Kamera tek: acikken yalniz sahibi yonetir.
        val sahibi = es == KameraService.es
        when (m) {
            is TaraIste ->
                if (!app.client.izinli(es, "tara")) app.client.send(es, PeerMessage.Err("kapali", "tara", m.id))
                else { taraEs = es; TaramaBildirim.goster(app) }
            is KameraAc -> when {
                !app.client.izinli(es, "kamera") -> app.client.send(es, PeerMessage.Err("kapali", "kamera", m.id))
                KameraService.calisiyor && !sahibi -> app.client.send(es, KameraDurum(acik = false, hata = "mesgul", id = m.id))
                else -> ac(es, m)
            }
            is KameraAyar -> if (sahibi) KameraService.ayar(app, m)
            is KameraKapat -> if (sahibi) KameraService.durdur(app, bildir = false)
            is KameraFoto -> if (!KameraService.calisiyor || !sahibi) app.client.send(es, PeerMessage.Err("kapali", "kamera", m.id)) else KameraService.foto(app, m.istekId)
            else -> {}
        }
    }

    private fun ac(es: EsId, m: KameraAc) {
        if (ContextCompat.checkSelfPermission(app, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            // Izin baglaminda istenir: kullanici bildirime dokununca gerekce + sistem istemi.
            bekleyenAc = EsMesaj(es, m)
            app.client.send(es, KameraDurum(acik = false, hata = "izin_yok", id = m.id))
            izinBildirimi(app)
            return
        }
        try {
            KameraService.baslat(app, es, m)
        } catch (e: Exception) {
            // Arka plandan kamera servisi baslatilamadi (Android 14+): dokununca on planda baslar.
            android.util.Log.w("NabizKamera", "servis baslatilamadi", e)
            bekleyenAc = EsMesaj(es, m)
            izinBildirimi(app)
        }
    }

    companion object {
        const val CHANNEL = "mac_kamera_istek"
        const val NOTIF_ISTEK = 7330

        fun izinBildirimi(ctx: Context) {
            val nm = ctx.getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Mac'ten kamera istekleri"), NotificationManager.IMPORTANCE_HIGH))
            }
            val pi = PendingIntent.getActivity(ctx, 30, KameraIzinActivity.intent(ctx), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val b = NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_nabiz)
                .setContentTitle(t("Mac telefon kamerasını istiyor"))
                .setContentText(t("Başlat'a dokunun; görüntü yalnız Mac'inize gider"))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setTimeoutAfter(2 * 60_000L)
                .setContentIntent(pi)
                .addAction(R.drawable.ic_act_kamera, t("Başlat"), pi)
            try { NotificationManagerCompat.from(ctx).notify(NOTIF_ISTEK, b.build()) } catch (_: SecurityException) { }
        }
    }
}
