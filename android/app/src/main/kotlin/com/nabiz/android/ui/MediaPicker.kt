package com.nabiz.android.ui

import com.nabiz.android.dil.t
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.border
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.lazy.items as rowItems
import com.nabiz.android.aktar.MediaItem
import com.nabiz.android.localsend.LsDevice
import com.nabiz.android.aktar.MediaRepo
import com.nabiz.android.aktar.MediaRules
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Nabiz ici fotograf / video secici: MediaStore izgarasi, coklu secim, yeniden eskiye, sayfali. Gonderim orijinal dosyadan yapilir. */
@Composable
fun MediaPicker(
    onClose: () -> Unit, onSend: (List<Uri>) -> Unit,
    macName: String? = null, macReady: Boolean = true,
    lsDevices: List<LsDevice> = emptyList(), onSendLs: (LsDevice, List<Uri>) -> Unit = { _, _ -> },
) {
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    var granted by remember { mutableStateOf(MediaRepo.granted(ctx)) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { granted = MediaRepo.granted(ctx) }
    val items = remember { mutableStateListOf<MediaItem>() }
    val selected = remember { mutableStateListOf<MediaItem>() }
    var end by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(false) }
    // Hedef secimi: LocalSend cihazi da varsa "Gonder" once Mac + LocalSend cihazlarini listeler.
    var choosing by remember { mutableStateOf(false) }
    val grid = rememberLazyGridState()
    BackHandler(onBack = onClose)

    suspend fun more() {
        if (loading || end) return
        loading = true
        val p = withContext(Dispatchers.IO) { MediaRepo.page(ctx, items.size) }
        items += p
        if (p.size < MediaRepo.PAGE) end = true
        loading = false
    }
    LaunchedEffect(granted) { if (granted && items.isEmpty()) more() }
    LaunchedEffect(granted) {
        if (!granted) return@LaunchedEffect
        snapshotFlow { (grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) to items.size }.collect { (last, n) ->
            if (n > 0 && last >= n - 30) more()
        }
    }

    Column(Modifier.fillMaxSize().background(c.bg)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.sm), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text(t("Vazgeç"), style = NabizType.rowTitle, color = c.accent, modifier = Modifier.heightIn(min = 48.dp).pressable { onClose() }.wrapContentHeight().padding(horizontal = Space.sm))
            Text(if (selected.isEmpty()) t("Fotoğraf ve video") else t("%1\$s seçili", selected.size), style = NabizType.headline, color = c.text)
            val can = selected.isNotEmpty()
            Text(
                t("Gönder"), style = NabizType.rowTitle.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Bold), color = if (can) c.accent else c.textTertiary,
                modifier = Modifier.heightIn(min = 48.dp).pressable(0.96f, can) { if (lsDevices.isEmpty()) onSend(selected.map { it.uri }) else choosing = true }.wrapContentHeight().padding(horizontal = Space.sm),
            )
        }
        if (!granted) {
            Column(Modifier.fillMaxSize().padding(Space.xl), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(t("Fotoğraflara erişim gerekli"), style = NabizType.headline, color = c.text, textAlign = TextAlign.Center)
                Text(
                    t("Orijinal dosyaları (konum ve çekim bilgisiyle) göndermek için izin ver."),
                    style = NabizType.body, color = c.textSecondary, textAlign = TextAlign.Center, modifier = Modifier.padding(top = Space.xs),
                )
                PrimaryButton(t("İzin ver"), Modifier.padding(top = Space.lg).fillMaxWidth()) { ask.launch(MediaRules.permissions(Build.VERSION.SDK_INT).toTypedArray()) }
            }
        } else if (items.isEmpty() && end) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text(t("Fotoğraf ya da video yok"), style = NabizType.body, color = c.textSecondary) }
        } else {
            Box(Modifier.fillMaxSize()) {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(3), state = grid, modifier = Modifier.fillMaxSize(),
                    horizontalArrangement = Arrangement.spacedBy(2.dp), verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    items(items, key = { it.uri.toString() }) { m ->
                        val on = selected.any { it.id == m.id && it.video == m.video }
                        Cell(m, on) { if (on) selected.removeAll { it.id == m.id && it.video == m.video } else selected += m }
                    }
                }
                if (choosing) TargetSheet(
                    macName, macReady, lsDevices,
                    onMac = { choosing = false; onSend(selected.map { it.uri }) },
                    onLs = { d -> choosing = false; onSendLs(d, selected.map { it.uri }) },
                    onDismiss = { choosing = false },
                )
            }
        }
    }
}

@Composable
private fun TargetSheet(
    macName: String?, macReady: Boolean, lsDevices: List<LsDevice>,
    onMac: () -> Unit, onLs: (LsDevice) -> Unit, onDismiss: () -> Unit,
) {
    val c = MaterialTheme.nabiz
    Box(
        Modifier.fillMaxSize().background(c.bg.copy(alpha = 0.6f)).pressable(1f) { onDismiss() },
        contentAlignment = Alignment.BottomCenter,
    ) {
        GlassSurface(
            Modifier.fillMaxWidth().padding(horizontal = Space.sm).pressable(1f) { },
            shape = androidx.compose.foundation.shape.RoundedCornerShape(topStart = com.nabiz.android.ui.theme.NabizShape.panel, topEnd = com.nabiz.android.ui.theme.NabizShape.panel),
        ) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.xl),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            Text(t("Nereye gönderilsin?"), style = NabizType.headline, color = c.text)
            androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(Space.sm, Alignment.CenterHorizontally), modifier = Modifier.fillMaxWidth()) {
                item("mac") { DeviceItem(macName ?: "Mac", if (macReady) t("Hazır") else t("Çevrimdışı"), com.nabiz.android.R.drawable.ic_aktar_mac, 72, null, macReady, onClick = onMac) }
                rowItems(lsDevices, key = { it.id }) { d ->
                    DeviceItem(d.alias, lsDurum(d), lsIcon(d.info.deviceType), 72, null) { onLs(d) }
                }
            }
        }
        }
    }
}

@Composable
private fun Cell(m: MediaItem, on: Boolean, onTap: () -> Unit) {
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    val bmp by produceState<android.graphics.Bitmap?>(null, m.uri) { value = withContext(Dispatchers.IO) { MediaRepo.thumbnail(ctx, m) } }
    Box(
        Modifier.aspectRatio(1f).background(c.fill).pressable(0.98f) { onTap() }
            .semantics { selected = on; contentDescription = if (m.video) "Video" else t("Fotoğraf") },
    ) {
        bmp?.let { Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        if (m.video) Text(
            "Video", style = NabizType.caption, color = Color.White,
            modifier = Modifier.align(Alignment.BottomStart).padding(Space.xs).background(Color.Black.copy(alpha = 0.55f), CircleShape).padding(horizontal = Space.sm, vertical = 2.dp),
        )
        if (on) Box(Modifier.fillMaxSize().background(c.accent.copy(alpha = 0.22f)))
        Box(
            Modifier.align(Alignment.TopEnd).padding(Space.sm).size(24.dp).clip(CircleShape)
                .background(if (on) c.accent else Color.Black.copy(alpha = 0.28f))
                .border(1.5.dp, Color.White.copy(alpha = if (on) 0f else 0.9f), CircleShape),
            contentAlignment = Alignment.Center,
        ) { if (on) Text("✓", style = NabizType.caption.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Bold), color = c.onAccent) }
    }
}
