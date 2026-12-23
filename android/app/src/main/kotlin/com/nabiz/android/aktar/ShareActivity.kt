package com.nabiz.android.aktar

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.Manifest
import android.os.Bundle
import android.content.Context
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.NabizApp
import com.nabiz.android.localsend.LsVisible
import com.nabiz.android.localsend.lsPeer
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.service.NabizService
import com.nabiz.android.ui.ShareSheet
import com.nabiz.android.ui.theme.NabizTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Paylas hedefi (ACTION_SEND / SEND_MULTIPLE, her tur): yari saydam alt sayfa; Mac'e dokununca Aktar servisi gonderir. */
class ShareActivity : ComponentActivity() {
    private var afterPermission: (() -> Unit)? = null
    private val locationPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        afterPermission?.invoke(); afterPermission = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val uris = sharedUris(intent).filter { PaylasimKurali.kabul(it.scheme, it.authority, packageName) }
        if (uris.isEmpty()) { finish(); return }
        val app = application as NabizApp
        NabizService.start(this)
        setContent {
            NabizTheme {
                val link by app.client.state.collectAsStateWithLifecycle()
                val enabled by app.aktarSettings.enabled.collectAsStateWithLifecycle()
                val lsOn by app.aktarSettings.localSend.collectAsStateWithLifecycle()
                val lsAll by app.localSend.devices.collectAsStateWithLifecycle()
                var sendingId by remember { mutableStateOf<String?>(null) }
                var total by remember { mutableStateOf<Long?>(null) }
                var sending by remember { mutableStateOf(false) }
                var dispatched by remember { mutableStateOf(false) }
                var stripped by remember { mutableStateOf(0) }
                var hasImages by remember { mutableStateOf(false) }
                val ready = link.phase == LinkPhase.READY
                LaunchedEffect(Unit) { app.localSend.announceNow() }
                LaunchedEffect(Unit) { total = withContext(Dispatchers.IO) { AktarFiles.totalSize(this@ShareActivity, uris) } }
                LaunchedEffect(Unit) {
                    withContext(Dispatchers.IO) {
                        hasImages = uris.any { (try { contentResolver.getType(it) } catch (_: Exception) { null } ?: "").startsWith("image/") }
                        stripped = AktarOriginal.resolve(this@ShareActivity, uris).stripped
                    }
                }
                // Ilk fotograf gonderiminde bir kez ACCESS_MEDIA_LOCATION istenir (reddedilirse tekrar sorulmaz).
                val needLocation = hasImages && !askedLocation() && !AktarOriginal.hasMediaLocation(this@ShareActivity)
                // Paylas akisinda izin ISTENMEZ: HyperOS/Android 14'te ACCESS_MEDIA_LOCATION "Fotograflar" izin grubuyla
                // birlikte sorulup kullaniciya galeriden yeniden fotograf sectiriyordu (cihazda goruldu). Izin yalniz
                // Nabiz'in kendi secicisinde istenir; burada verilmisse kullanilir, verilmemisse gelen dosya aynen gider.
                fun withLocation(go: () -> Unit) = go()
                fun send() {
                    if (sending || !ready || !enabled) return
                    sending = true
                    withLocation { AktarService.send(this@ShareActivity, uris); dispatched = true }
                }
                fun sendLs(d: com.nabiz.android.localsend.LsDevice) {
                    if (sending) return
                    sending = true
                    sendingId = d.id
                    withLocation { AktarService.sendLs(this@ShareActivity, uris, d.id); dispatched = true }
                }
                // Direct Share (Mac kisayolu) da bu sayfayi acar, kendiliginden GONDERMEZ: EXTRA_SHORTCUT_ID'yi her uygulama
                // yazabilir, dokunus olmadan Mac'e dosya yollatabilirdi.
                // Sayfa, gonderim gercekten baslatilinca (izin penceresi kapaninca) kapanir.
                LaunchedEffect(dispatched) { if (dispatched) { delay(700); finish() } }
                ShareSheet(
                    count = uris.size, totalBytes = total,
                    macName = link.macName ?: app.store.pinned.value?.name,
                    ready = ready, enabled = enabled, sending = sending,
                    onSend = ::send, onRetry = { app.client.rescan(); app.localSend.announceNow() }, onDismiss = { finish() },
                    note = if (stripped > 0) AktarText.STRIPPED_WARNING else null,
                    lsDevices = if (lsOn) LsVisible.filter(lsAll, link.lsPeer()) else emptyList(), onSendLs = ::sendLs, sendingId = sendingId,
                )
            }
        }
    }

    private fun askedLocation() = getSharedPreferences("nabiz_aktar", Context.MODE_PRIVATE).getBoolean("asked_media_location", false)
    private fun markAskedLocation() = getSharedPreferences("nabiz_aktar", Context.MODE_PRIVATE).edit().putBoolean("asked_media_location", true).apply()

    companion object {
        /** Paylasilan dosya uri'leri (ClipData once, yoksa EXTRA_STREAM). Duz metin paylasimi bos doner. */
        fun sharedUris(i: Intent): List<Uri> {
            val out = LinkedHashSet<Uri>()
            i.clipData?.let { c -> for (n in 0 until c.itemCount) c.getItemAt(n).uri?.let { out += it } }
            if (out.isEmpty()) {
                if (i.action == Intent.ACTION_SEND_MULTIPLE) {
                    val l = if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    else @Suppress("DEPRECATION") i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                    l?.let { out += it }
                } else {
                    val u = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                    else @Suppress("DEPRECATION") i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                    u?.let { out += it }
                }
            }
            return out.toList()
        }
    }
}
