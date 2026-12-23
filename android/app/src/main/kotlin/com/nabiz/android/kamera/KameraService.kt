package com.nabiz.android.kamera

import com.nabiz.android.dil.t
import com.nabiz.android.peer.KameraYon

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.ImageFormat
import android.graphics.Rect
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.MeteringRectangle
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.util.Range
import android.view.Surface
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.nabiz.android.NabizApp
import com.nabiz.android.R
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.AktarFrameReader
import com.nabiz.android.peer.FrameTransport
import com.nabiz.android.peer.KameraAc
import com.nabiz.android.peer.KameraAyar
import com.nabiz.android.peer.KameraCrypto
import com.nabiz.android.peer.KameraDurum
import com.nabiz.android.peer.KameraFraming
import com.nabiz.android.peer.KameraKapat
import com.nabiz.android.peer.KameraProfil
import com.nabiz.android.peer.PeerSealer
import com.nabiz.android.peer.RelayGuestTransport
import com.nabiz.android.peer.TcpTransport
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Bolum 22.1: telefon kamerasi Mac'te. Camera2 -> MediaCodec H.264 (Surface girisi, CBR, 1 sn anahtar kare) -> ayri sifreli
 * veri baglantisi (`kamera.baglan`, 0x03 video paketi). On plan servis turu `camera`; ekran kapaliyken de calisir.
 * Gizlilik: suresince kalici bildirim "Mac kameranizi kullaniyor · Durdur".
 */
class KameraService : Service() {
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler
    private var codec: MediaCodec? = null
    private var encoderSurface: Surface? = null
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var jpeg: ImageReader? = null
    private var transport: FrameTransport? = null
    private var sealer: PeerSealer? = null
    private var wake: PowerManager.WakeLock? = null
    private val kuyruk = ArrayBlockingQueue<ByteArray>(12)
    @Volatile private var bitti = false
    private var profil = KameraProfil(1080, 30, 8_000_000)
    private var lens = "arka"
    private var zoom = 1.0
    private var fener = false
    private var csd: ByteArray? = null
    private var atla = false
    private var aktiveArray: Rect? = null
    private var maxZoom = 1f
    private var bekleyenFoto: String? = null
    /** Goruntu yonu (0x01 `yon`): sensor yonu ve fiziksel cihaz donusu (90 derecelik adim). */
    @Volatile private var sensorDerece = 90
    @Volatile private var cihazDerece = 0
    private var sonYon: Pair<Int, Boolean>? = null
    private var yonDinleyici: android.view.OrientationEventListener? = null
    private val app get() = application as NabizApp
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("NabizKamera").also { it.start() }
        handler = Handler(thread.looper)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_DURDUR -> { durdurIc(bildir = intent.getBooleanExtra(EXTRA_BILDIR, true)); return START_NOT_STICKY }
            ACTION_AYAR -> { handler.post { ayarUygula(intent) }; return START_NOT_STICKY }
            ACTION_FOTO -> { intent.getStringExtra(EXTRA_ISTEK)?.let { id -> handler.post { fotoCek(id) } }; return START_NOT_STICKY }
        }
        if (!calisiyor) es = intent?.getStringExtra(EXTRA_ES)?.let(::EsId)
        try {
            ServiceCompat.startForeground(
                this, NOTIF_ID, bildirim(),
                if (Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0,
            )
        } catch (e: Exception) {
            android.util.Log.w("NabizKamera", "on plan baslatilamadi", e)
            yolla(KameraDurum(acik = false, hata = "desteklenmiyor"))
            stopSelf(); return START_NOT_STICKY
        }
        if (calisiyor) return START_NOT_STICKY
        calisiyor = true
        lens = intent?.getStringExtra(EXTRA_LENS) ?: "arka"
        val link = es?.let(app.client::aktarLink)
        if (link == null) { yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(false); return START_NOT_STICKY }
        profil = KameraProfil.sec(intent?.getIntExtra(EXTRA_BOY, 1080) ?: 1080, intent?.getIntExtra(EXTRA_FPS, 30) ?: 30, uzak = link.relayWs != null)
        wake = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "nabiz:kamera").apply { setReferenceCounted(false); acquire(4 * 3600_000L) }
        io.launch { baglanVeYaz(link) }
        return START_NOT_STICKY
    }

    // --- Veri baglantisi --------------------------------------------------------------------------------------

    private fun baglanVeYaz(link: com.nabiz.android.peer.AktarLink) {
        val oturum = UUID.randomUUID().toString()
        try {
            val tr: FrameTransport = if (link.relayWs != null) {
                RelayGuestTransport.open(link.relayWs, hizBytesPerSec = 4_000_000L / 8 * 2)
            } else {
                val s = Socket()
                s.tcpNoDelay = true   // canli goruntu: gecikme once
                s.connect(InetSocketAddress(link.host, AktarManager.DATA_PORT), 5_000)
                TcpTransport(s)
            }
            transport = tr
            AktarFrameReader.writePlain(tr.output, KameraFraming.baglan(oturum))
            val keys = KameraCrypto.deriveKeys(link.okm, oturum)
            sealer = PeerSealer(keys.telToMac)
            handler.post { yonDinle(); kameraAc() }
            // Okuyucu: Mac kapatirsa servis durur (Mac'ten gelen icerik su an kullanilmaz).
            io.launch {
                try { while (!bitti && AktarFrameReader.read(tr.input) != null) Unit } catch (_: Exception) { }
                if (!bitti) durdurIc(bildir = false)
            }
            yaz(KameraFraming.jsonPlain(KameraFraming.cozunurluk(profil.genislik, profil.boy)))
            while (!bitti) {
                val p = kuyruk.poll(500, TimeUnit.MILLISECONDS) ?: continue
                yaz(p)
            }
        } catch (e: Exception) {
            android.util.Log.w("NabizKamera", "veri baglantisi", e)
            if (!bitti) { yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(bildir = false) }
        }
    }

    /** Akis basinda, lens degisiminde ve cihaz donunce Mac'e `{"t":"yon","derece","ayna"}` (0x01) yollar. */
    private fun yonGonder(zorla: Boolean) {
        val y = KameraYon.hesap(sensorDerece, cihazDerece, lens == "on")
        synchronized(this) {
            if (!zorla && y == sonYon) return
            // Kuyruk doluysa sonYon guncellenmez: sonraki donus/lens olayinda yeniden denenir.
            if (kuyruk.offer(KameraFraming.jsonPlain(KameraFraming.yon(y.first, y.second)))) sonYon = y
        }
    }

    private fun yonDinle() {
        if (yonDinleyici != null) return
        yonDinleyici = object : android.view.OrientationEventListener(this) {
            override fun onOrientationChanged(aci: Int) {
                val yeni = KameraYon.yuvarla(aci, cihazDerece)
                if (yeni != cihazDerece) { cihazDerece = yeni; yonGonder(zorla = false) }
            }
        }.also { if (it.canDetectOrientation()) it.enable() }
    }

    private fun yaz(plain: ByteArray) {
        val pkt = sealer!!.seal(plain)
        val out = ByteBuffer.allocate(4 + pkt.size).putInt(pkt.size).put(pkt).array()
        transport!!.output.apply { write(out); flush() }
    }

    // --- Kamera ve kodlayici -----------------------------------------------------------------------------------

    private fun kodlayiciKur() {
        val f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, profil.genislik, profil.boy).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, profil.bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, profil.fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
        }
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        c.setCallback(object : MediaCodec.Callback() {
            override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {}
            override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {}
            override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) { android.util.Log.w("NabizKamera", "kodlayici", e) }
            override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
                try {
                    val buf = codec.getOutputBuffer(index) ?: return
                    val data = ByteArray(info.size).also { buf.position(info.offset); buf.get(it, 0, info.size) }
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) { csd = data; return }
                    val key = info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                    // Anahtar karede SPS/PPS basa eklenir: Mac her anahtar karede cozmeye baslayabilir.
                    val au = if (key) (csd ?: ByteArray(0)) + data else data
                    if (au.size > KameraFraming.MAX_AU) return
                    // Mac gec kalirsa (kuyrukta 3'ten cok kare) sonraki anahtar kareye kadar kare atlanir (bolum 22.1).
                    if (!key && (atla || kuyruk.size > 3)) {
                        if (!atla) { atla = true; codec.setParameters(android.os.Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) }) }
                        return
                    }
                    if (key && atla) { kuyruk.clear(); atla = false }
                    kuyruk.offer(KameraFraming.videoPlain(info.presentationTimeUs.coerceAtLeast(0), key, au))
                } finally {
                    try { codec.releaseOutputBuffer(index, false) } catch (_: Exception) { }
                }
            }
        }, handler)
        c.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        encoderSurface = c.createInputSurface()
        c.start()
        codec = c
    }

    @SuppressLint("MissingPermission")
    private fun kameraAc() {
        if (bitti) return
        val cm = getSystemService(CAMERA_SERVICE) as CameraManager
        val yuz = if (lens == "on") CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        val id = cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == yuz }
        if (id == null) { yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(false); return }
        val ch = cm.getCameraCharacteristics(id)
        aktiveArray = ch.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        sensorDerece = ch.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        yonGonder(zorla = true)
        maxZoom = if (Build.VERSION.SDK_INT >= 30) ch.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)?.upper ?: 1f
        else ch.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1f
        val jpegBoy = ch.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)?.getOutputSizes(ImageFormat.JPEG)?.maxByOrNull { it.width.toLong() * it.height }
        jpeg?.close()
        jpeg = jpegBoy?.let { s -> ImageReader.newInstance(s.width, s.height, ImageFormat.JPEG, 1).also { r -> r.setOnImageAvailableListener({ fotoKaydet(it) }, handler) } }
        if (codec == null) try { kodlayiciKur() } catch (e: Exception) {
            android.util.Log.w("NabizKamera", "kodlayici kurulamadi", e)
            yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(false); return
        }
        try {
            cm.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(d: CameraDevice) { camera = d; oturumKur(d) }
                override fun onDisconnected(d: CameraDevice) { d.close(); if (!bitti) { yolla(KameraDurum(acik = false, hata = "mesgul")); durdurIc(false) } }
                override fun onError(d: CameraDevice, error: Int) {
                    d.close()
                    val h = if (error == ERROR_CAMERA_IN_USE || error == ERROR_MAX_CAMERAS_IN_USE) "mesgul" else "desteklenmiyor"
                    yolla(KameraDurum(acik = false, hata = h)); durdurIc(false)
                }
            }, handler)
        } catch (e: SecurityException) {
            yolla(KameraDurum(acik = false, hata = "izin_yok")); durdurIc(false)
        } catch (e: Exception) {
            yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(false)
        }
    }

    private fun oturumKur(d: CameraDevice) {
        val yuzeyler = listOfNotNull(encoderSurface, jpeg?.surface)
        @Suppress("DEPRECATION")
        d.createCaptureSession(yuzeyler, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(s: CameraCaptureSession) {
                session = s
                istekYenile(null)
                yolla(KameraDurum(acik = true, lens = lens, boy = profil.boy, fps = profil.fps))
            }
            override fun onConfigureFailed(s: CameraCaptureSession) {
                yolla(KameraDurum(acik = false, hata = "desteklenmiyor")); durdurIc(false)
            }
        }, handler)
    }

    private fun istekYenile(odak: MeteringRectangle?) {
        val d = camera ?: return
        val s = session ?: return
        val surf = encoderSurface ?: return
        try {
            val b = d.createCaptureRequest(CameraDevice.TEMPLATE_RECORD)
            b.addTarget(surf)
            b.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(profil.fps, profil.fps))
            b.set(CaptureRequest.FLASH_MODE, if (fener) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
            zoomUygula(b)
            if (odak != null) {
                b.set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(odak))
                b.set(CaptureRequest.CONTROL_AE_REGIONS, arrayOf(odak))
                b.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_AUTO)
                b.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_START)
                s.capture(b.build(), null, handler)
                b.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
            } else {
                b.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
            }
            s.setRepeatingRequest(b.build(), null, handler)
        } catch (e: Exception) {
            android.util.Log.w("NabizKamera", "istek", e)
        }
    }

    private fun zoomUygula(b: CaptureRequest.Builder) {
        val z = zoom.toFloat().coerceIn(1f, maxZoom.coerceAtLeast(1f))
        if (Build.VERSION.SDK_INT >= 30) b.set(CaptureRequest.CONTROL_ZOOM_RATIO, z)
        else aktiveArray?.let { a ->
            val w = (a.width() / z).toInt(); val h = (a.height() / z).toInt()
            b.set(CaptureRequest.SCALER_CROP_REGION, Rect(a.centerX() - w / 2, a.centerY() - h / 2, a.centerX() + w / 2, a.centerY() + h / 2))
        }
    }

    private fun ayarUygula(i: Intent) {
        if (!calisiyor) return
        i.getStringExtra(EXTRA_LENS)?.takeIf { it != lens }?.let { yeni ->
            lens = yeni
            try { session?.close() } catch (_: Exception) { }
            try { camera?.close() } catch (_: Exception) { }
            session = null; camera = null
            kameraAc()
            return
        }
        if (i.hasExtra(EXTRA_ZOOM)) zoom = i.getDoubleExtra(EXTRA_ZOOM, 1.0)
        if (i.hasExtra(EXTRA_FENER)) fener = i.getBooleanExtra(EXTRA_FENER, false)
        val odak = if (i.hasExtra(EXTRA_ODAK_X)) aktiveArray?.let { a ->
            val x = (i.getDoubleExtra(EXTRA_ODAK_X, 0.5).coerceIn(0.0, 1.0) * a.width()).toInt()
            val y = (i.getDoubleExtra(EXTRA_ODAK_Y, 0.5).coerceIn(0.0, 1.0) * a.height()).toInt()
            val r = a.width() / 20
            MeteringRectangle(Rect((x - r).coerceAtLeast(0), (y - r).coerceAtLeast(0), (x + r).coerceAtMost(a.width() - 1), (y + r).coerceAtMost(a.height() - 1)), MeteringRectangle.METERING_WEIGHT_MAX - 1)
        } else null
        istekYenile(odak)
        yolla(KameraDurum(acik = true, lens = lens, boy = profil.boy, fps = profil.fps))
    }

    private fun fotoCek(istekId: String) {
        val d = camera ?: return
        val s = session ?: return
        val r = jpeg ?: return
        bekleyenFoto = istekId
        try {
            val b = d.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE)
            b.addTarget(r.surface)
            encoderSurface?.let { b.addTarget(it) }
            b.set(CaptureRequest.FLASH_MODE, if (fener) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
            zoomUygula(b)
            s.capture(b.build(), null, handler)
        } catch (e: Exception) { android.util.Log.w("NabizKamera", "foto", e) }
    }

    /** Tam cozunurluklu foto: onbellege yazilir, Aktar `oto:"istek"` ile Mac'e gider. */
    private fun fotoKaydet(r: ImageReader) {
        val img = r.acquireLatestImage() ?: return
        val bytes = try { img.planes[0].buffer.let { b -> ByteArray(b.remaining()).also { b.get(it) } } } finally { img.close() }
        if (bekleyenFoto == null) return
        bekleyenFoto = null
        io.launch {
            val dir = File(cacheDir, "kamera").apply { mkdirs() }
            val sinir = System.currentTimeMillis() - 24 * 3600_000L
            dir.listFiles()?.filter { it.lastModified() < sinir }?.forEach { it.delete() }
            val ad = "Foto " + java.text.SimpleDateFormat("yyyy-MM-dd HH.mm.ss", java.util.Locale.ROOT).format(java.util.Date()) + ".jpg"
            val f = File(dir, ad).apply { writeBytes(bytes) }
            es?.let { app.aktar.offerPrepared(it, listOf(AktarFile(0, ad, f.length(), "image/jpeg", f.lastModified() / 1000)), mapOf(0 to Uri.fromFile(f)), "istek") }
        }
    }

    // --- Durdurma ---------------------------------------------------------------------------------------------

    private fun yolla(m: PeerMessage) { es?.let { app.client.send(it, m) } }

    private fun durdurIc(bildir: Boolean) {
        if (bitti) return
        bitti = true
        if (calisiyor && bildir) yolla(KameraKapat())
        calisiyor = false
        handler.post {
            try { session?.close() } catch (_: Exception) { }
            try { camera?.close() } catch (_: Exception) { }
            try { codec?.stop() } catch (_: Exception) { }
            try { codec?.release() } catch (_: Exception) { }
            try { encoderSurface?.release() } catch (_: Exception) { }
            try { jpeg?.close() } catch (_: Exception) { }
            session = null; camera = null; codec = null; encoderSurface = null; jpeg = null
        }
        try { yonDinleyici?.disable() } catch (_: Exception) { }
        yonDinleyici = null
        try { transport?.close() } catch (_: Exception) { }
        try { wake?.release() } catch (_: Exception) { }
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (!bitti) durdurIc(bildir = true)
        thread.quitSafely()
        super.onDestroy()
    }

    private fun bildirim(): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Kamera kullanımda"), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        }
        val dur = PendingIntent.getService(
            this, 31, Intent(this, KameraService::class.java).setAction(ACTION_DURDUR).putExtra(EXTRA_BILDIR, true),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_act_kamera)
            .setContentTitle(t("Mac kameranızı kullanıyor"))
            .setContentText(t("Görüntü yalnız eşleşmiş Mac'inize gider"))
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(packageManager.getLaunchIntentForPackage(packageName)?.let { PendingIntent.getActivity(this, 32, it, PendingIntent.FLAG_IMMUTABLE) })
            .addAction(R.drawable.ic_act_kamera, t("Durdur"), dur)
            .build()
    }

    companion object {
        @Volatile var calisiyor = false
            private set
        /** Kamerayi isteyen es: goruntu, durum ve foto yalniz ona gider. */
        @Volatile var es: EsId? = null
            private set
        private const val EXTRA_ES = "es"
        const val CHANNEL = "kamera_kullanimda"
        const val NOTIF_ID = 7331
        private const val ACTION_DURDUR = "com.nabiz.android.kamera.DURDUR"
        private const val ACTION_AYAR = "com.nabiz.android.kamera.AYAR"
        private const val ACTION_FOTO = "com.nabiz.android.kamera.FOTO"
        private const val EXTRA_LENS = "lens"
        private const val EXTRA_BOY = "boy"
        private const val EXTRA_FPS = "fps"
        private const val EXTRA_ZOOM = "zoom"
        private const val EXTRA_FENER = "fener"
        private const val EXTRA_ODAK_X = "odakX"
        private const val EXTRA_ODAK_Y = "odakY"
        private const val EXTRA_ISTEK = "istekId"
        private const val EXTRA_BILDIR = "bildir"

        fun baslat(ctx: Context, es: EsId, m: KameraAc) {
            val i = Intent(ctx, KameraService::class.java).putExtra(EXTRA_LENS, m.lens).putExtra(EXTRA_BOY, m.boy).putExtra(EXTRA_FPS, m.fps).putExtra(EXTRA_ES, es.anahtar)
            ContextCompat.startForegroundService(ctx, i)
        }

        fun ayar(ctx: Context, m: KameraAyar) {
            if (!calisiyor) return
            val i = Intent(ctx, KameraService::class.java).setAction(ACTION_AYAR)
            m.lens?.let { i.putExtra(EXTRA_LENS, it) }
            m.zoom?.let { i.putExtra(EXTRA_ZOOM, it) }
            m.fener?.let { i.putExtra(EXTRA_FENER, it) }
            m.odak?.let { i.putExtra(EXTRA_ODAK_X, it.x).putExtra(EXTRA_ODAK_Y, it.y) }
            ctx.startService(i)
        }

        fun foto(ctx: Context, istekId: String) {
            if (!calisiyor) return
            ctx.startService(Intent(ctx, KameraService::class.java).setAction(ACTION_FOTO).putExtra(EXTRA_ISTEK, istekId))
        }

        fun durdur(ctx: Context, bildir: Boolean) {
            if (!calisiyor) return
            ctx.startService(Intent(ctx, KameraService::class.java).setAction(ACTION_DURDUR).putExtra(EXTRA_BILDIR, bildir))
        }
    }
}
