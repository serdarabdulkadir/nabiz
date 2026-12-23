package com.nabiz.android.tarama

import com.nabiz.android.dil.t
import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import com.nabiz.android.NabizApp
import com.nabiz.android.aktar.AktarService
import com.nabiz.android.peer.AktarFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Bolum 22.2: gorunmez etkinlik; Google ML Kit belge tarayicisini acar, sonuc PDF'ini Mac'e Aktar ile yollar.
 * Mac istediyse (`tara.iste` bildirimi) teklif `oto:"istek"` ile gider (Mac sormadan kabul eder).
 */
class TaramaActivity : ComponentActivity() {
    private var istek = false

    private val tarayici = registerForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { r ->
        if (r.resultCode == Activity.RESULT_OK) {
            val pdf = GmsDocumentScanningResult.fromActivityResultIntent(r.data)?.pdf?.uri
            if (pdf != null) gonder(pdf) else toast(t("Tarama okunamadı"))
        }
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        istek = intent.getBooleanExtra(EXTRA_ISTEK, false)
        getSystemService(NotificationManager::class.java)?.cancel(TaramaBildirim.NOTIF_ID)
        if (savedInstanceState != null) return
        com.nabiz.android.service.NabizService.start(this)
        val app = application as NabizApp
        // Once baglanti: taranan belge gidecek yer yoksa kullaniciyi bosuna tarayiciya sokma.
        if (hedefEs(app)?.let(app.client::aktarLink) == null) { toast(t("Mac'e bağlı değil")); finish(); return }
        // Mac istemediyse normal aktarim: Aktar anahtari kapaliysa gonderilmez.
        if (!istek && !app.aktarSettings.enabled.value) { toast(t("Aktar kapalı: Nabız ayarlarından açın")); finish(); return }
        val opts = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_PDF)
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
            .build()
        GmsDocumentScanning.getClient(opts).getStartScanIntent(this)
            .addOnSuccessListener { tarayici.launch(IntentSenderRequest.Builder(it).build()) }
            .addOnFailureListener { toast(t("Belge tarama bu cihazda desteklenmiyor")); finish() }
    }

    private fun gonder(kaynak: Uri) {
        val app = application as NabizApp
        val ad = t("Tarama ") + SimpleDateFormat("yyyy-MM-dd HH.mm.ss", Locale.ROOT).format(Date()) + ".pdf"
        val ist = istek
        scope.launch {
            val dosya = kopyala(app, kaynak, ad) ?: run { toastAna(app, t("Tarama okunamadı")); return@launch }
            try { AktarService.ensureRunning(app) } catch (_: Exception) { }
            val f = AktarFile(0, ad, dosya.length(), "application/pdf", dosya.lastModified() / 1000)
            val es = hedefEs(app, ist)
            val ok = es != null && app.aktar.offerPrepared(es, listOf(f), mapOf(0 to Uri.fromFile(dosya)), if (ist) "istek" else null)
            if (!ok) toastAna(app, t("Tarama Mac'e gönderilemedi"))
        }
    }

    /** Mac istediyse isteyen es; degilse secili hedef. */
    private fun hedefEs(app: NabizApp, ist: Boolean = istek) = (if (ist) app.dalga3.taraEs else null) ?: app.client.hedef

    private fun toast(m: String) = Toast.makeText(this, m, Toast.LENGTH_SHORT).show()

    companion object {
        const val EXTRA_ISTEK = "istek"
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        fun intent(ctx: Context, istek: Boolean): Intent =
            Intent(ctx, TaramaActivity::class.java).putExtra(EXTRA_ISTEK, istek).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        private fun toastAna(ctx: Context, m: String) {
            android.os.Handler(android.os.Looper.getMainLooper()).post { Toast.makeText(ctx, m, Toast.LENGTH_SHORT).show() }
        }

        /** Tarayici ciktisi gecici; gonderim bitene dek kalsin diye uygulama onbellegine kopyalanir (1 gunden eski taramalar silinir). */
        private fun kopyala(ctx: Context, kaynak: Uri, ad: String): File? = try {
            val dir = File(ctx.cacheDir, "tarama").apply { mkdirs() }
            val sinir = System.currentTimeMillis() - 24 * 3600_000L
            dir.listFiles()?.filter { it.lastModified() < sinir }?.forEach { it.delete() }
            val hedef = File(dir, ad)
            ctx.contentResolver.openInputStream(kaynak)?.use { i -> hedef.outputStream().use { o -> i.copyTo(o) } } ?: throw IllegalStateException()
            hedef
        } catch (_: Exception) { null }
    }
}
