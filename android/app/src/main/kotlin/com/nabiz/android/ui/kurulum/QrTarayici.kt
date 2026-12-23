package com.nabiz.android.ui.kurulum

import com.nabiz.android.dil.t
import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import android.view.TextureView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.nabiz.android.ui.PrimaryButton
import com.nabiz.android.ui.SecondaryButton
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/** Bolum 24.1: Google code scanner (kamera izni yok); GMS ya da tarayici modulu yoksa `onYedek` (ZXing ekrani). */
object QrTarama {
    fun gmsVar(ctx: Context): Boolean = try {
        GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(ctx) == ConnectionResult.SUCCESS
    } catch (_: Exception) { false }

    fun baslat(ctx: Context, onKod: (String) -> Unit, onIptal: () -> Unit, onYedek: () -> Unit) {
        if (!gmsVar(ctx)) { onYedek(); return }
        try {
            val opt = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).enableAutoZoom().build()
            GmsBarcodeScanning.getClient(ctx, opt).startScan()
                .addOnSuccessListener { b -> b.rawValue?.let(onKod) ?: onIptal() }
                .addOnCanceledListener { onIptal() }
                .addOnFailureListener { e ->
                    android.util.Log.w("NabizQr", "code scanner acilamadi, ZXing yedegi", e)
                    onYedek()
                }
        } catch (e: Exception) {
            android.util.Log.w("NabizQr", "code scanner yok", e)
            onYedek()
        }
    }
}

/** GMS'siz cihazlar icin tam ekran tarayici: Camera2 + ZXing. CAMERA izni burada, gerekcesiyle istenir. */
@Composable
fun ZxingTarayici(onKod: (String) -> Unit, onKapat: () -> Unit) {
    val ctx = LocalContext.current
    val c = MaterialTheme.nabiz
    var izin by remember { mutableStateOf(ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var reddedildi by remember { mutableStateOf(false) }
    var hata by remember { mutableStateOf<String?>(null) }
    val istem = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> izin = ok; reddedildi = !ok }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (izin && hata == null) {
            KameraOnizleme(onKod = onKod, onHata = { hata = it })
            Box(
                Modifier.align(Alignment.Center).size(240.dp)
                    .border(3.dp, c.accent, androidx.compose.foundation.shape.RoundedCornerShape(NabizShape.tile))
                    .semantics { contentDescription = t("QR çerçevesi") },
            )
        }
        Column(
            Modifier.fillMaxWidth().align(Alignment.BottomCenter).statusBarsPadding().navigationBarsPadding()
                .background(c.bg.copy(alpha = 0.92f)).padding(Space.xl),
            verticalArrangement = Arrangement.spacedBy(Space.md),
        ) {
            val baslik = when {
                hata != null -> hata!!
                !izin && reddedildi -> t("Kamera izni verilmedi. QR'ı okumak için Ayarlar'dan kamera iznini açın ya da QR olmadan eşleşin.")
                !izin -> t("Mac'teki QR'ı okumak için kameraya bir kez izin verin. Görüntü cihazdan çıkmaz.")
                else -> t("Mac'teki QR'ı çerçeveye getirin")
            }
            Text(baslik, style = NabizType.body, color = c.text, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            if (!izin) PrimaryButton(if (reddedildi) t("Yeniden iste") else t("Kameraya izin ver"), Modifier.fillMaxWidth()) { istem.launch(Manifest.permission.CAMERA) }
            SecondaryButton(t("Vazgeç"), Modifier.fillMaxWidth(), onClick = onKapat)
        }
    }
}

@SuppressLint("MissingPermission")
@Composable
private fun KameraOnizleme(onKod: (String) -> Unit, onHata: (String) -> Unit) {
    val ctx = LocalContext.current
    val durum = remember { TaramaOturumu(ctx, onKod, onHata) }
    DisposableEffect(Unit) { onDispose { durum.kapat() } }
    LaunchedEffect(Unit) { durum.baslatIplik() }
    AndroidView(
        factory = { context ->
            TextureView(context).apply {
                surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                    override fun onSurfaceTextureAvailable(st: SurfaceTexture, w: Int, h: Int) = durum.ac(st)
                    override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, w: Int, h: Int) {}
                    override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean { durum.kapat(); return true }
                    override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
                }
            }
        },
        modifier = Modifier.fillMaxSize().semantics { contentDescription = t("Kamera görüntüsü") },
    )
}

/** Camera2 oturumu: onizleme + 640x480 YUV kare, Y duzlemi ZXing'e (yalniz QR). */
private class TaramaOturumu(private val ctx: Context, private val onKod: (String) -> Unit, private val onHata: (String) -> Unit) {
    private var iplik: HandlerThread? = null
    private var handler: Handler? = null
    private var kamera: CameraDevice? = null
    private var okuyucu: ImageReader? = null
    @Volatile private var bitti = false
    private val zxing = MultiFormatReader().apply {
        setHints(mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true))
    }
    private val ana = Handler(android.os.Looper.getMainLooper())

    fun baslatIplik() {
        if (iplik != null) return
        iplik = HandlerThread("nabiz-qr").also { it.start(); handler = Handler(it.looper) }
    }

    @SuppressLint("MissingPermission")
    fun ac(st: SurfaceTexture) {
        baslatIplik()
        val cm = ctx.getSystemService(CameraManager::class.java)
        val id = try {
            cm.cameraIdList.firstOrNull { cm.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK }
                ?: cm.cameraIdList.firstOrNull()
        } catch (_: Exception) { null }
        if (id == null) { onHata(t("Bu cihazda kamera bulunamadı. QR olmadan eşleşin.")); return }
        st.setDefaultBufferSize(1280, 720)
        val r = ImageReader.newInstance(640, 480, ImageFormat.YUV_420_888, 2)
        okuyucu = r
        r.setOnImageAvailableListener({ ir ->
            val img = try { ir.acquireLatestImage() } catch (_: Exception) { null } ?: return@setOnImageAvailableListener
            try {
                if (bitti) return@setOnImageAvailableListener
                val p = img.planes[0]
                val w = img.width; val h = img.height
                val stride = p.rowStride
                val buf = p.buffer
                val y = ByteArray(stride * h)
                buf.get(y, 0, minOf(y.size, buf.remaining()))
                val src = PlanarYUVLuminanceSource(y, stride, h, 0, 0, w, h, false)
                val sonuc = try { zxing.decodeWithState(BinaryBitmap(HybridBinarizer(src))) } catch (_: Exception) { null } finally { zxing.reset() }
                val metin = sonuc?.text
                if (metin != null && !bitti) { bitti = true; ana.post { onKod(metin) } }
            } finally { img.close() }
        }, handler)
        try {
            cm.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(cd: CameraDevice) {
                    kamera = cd
                    val onizleme = Surface(st)
                    val istek = cd.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        addTarget(onizleme); addTarget(r.surface)
                        set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                    }
                    @Suppress("DEPRECATION")
                    cd.createCaptureSession(listOf(onizleme, r.surface), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) {
                            try { s.setRepeatingRequest(istek.build(), null, handler) } catch (_: Exception) { }
                        }
                        override fun onConfigureFailed(s: CameraCaptureSession) { ana.post { onHata(t("Kamera başlatılamadı. QR olmadan eşleşin.")) } }
                    }, handler)
                }
                override fun onDisconnected(cd: CameraDevice) { cd.close(); kamera = null }
                override fun onError(cd: CameraDevice, error: Int) {
                    cd.close(); kamera = null
                    ana.post { onHata(t("Kamera başka bir uygulamada kullanılıyor. Kapatıp yeniden deneyin.")) }
                }
            }, handler)
        } catch (e: Exception) {
            onHata(t("Kamera açılamadı. QR olmadan eşleşin."))
        }
    }

    fun kapat() {
        bitti = true
        try { kamera?.close() } catch (_: Exception) { }
        kamera = null
        try { okuyucu?.close() } catch (_: Exception) { }
        okuyucu = null
        iplik?.quitSafely(); iplik = null; handler = null
    }
}
