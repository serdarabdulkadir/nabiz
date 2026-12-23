package com.nabiz.android.ui.mac

import com.nabiz.android.dil.t
import android.content.Context
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.dosya.MacDosyaMantik
import com.nabiz.android.peer.DosyaOge
import com.nabiz.android.ui.GlassSurface
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.PrimaryButton
import com.nabiz.android.ui.SecondaryButton
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Duzeltme spesifikasyonu B: Mac dosyasi tam boy onizleme. Saga-sola kaydirarak klasordeki komsu dosyalar,
// iki parmakla yakinlastir / kaydir, ustte ad + boyut + tarih, altta Indir ve Paylas.

@Composable
internal fun MacDosyaOnizleyici(ogeler: List<DosyaOge>, baslangic: Int, klasor: String, vm: MacDosyaVM, onClose: () -> Unit) {
    val ctx = LocalContext.current
    val c = MaterialTheme.nabiz
    val onizlemeler by vm.onizlemeler.collectAsStateWithLifecycle()
    val pager = rememberPagerState(initialPage = baslangic.coerceIn(0, (ogeler.size - 1).coerceAtLeast(0))) { ogeler.size }
    var not by remember { mutableStateOf<String?>(null) }
    var olcek by remember { mutableFloatStateOf(1f) }
    val scope = rememberCoroutineScope()
    BackHandler(onBack = onClose)
    if (ogeler.isEmpty()) { onClose(); return }
    val o = ogeler[pager.currentPage.coerceIn(0, ogeler.size - 1)]
    val yol = MacDosyaMantik.birlestir(klasor, o.ad)
    // Gecerli sayfa ve iki komsusu istenir (kaydirinca hazir olsun).
    LaunchedEffect(pager.currentPage) {
        olcek = 1f; not = null
        for (i in listOf(pager.currentPage, pager.currentPage + 1, pager.currentPage - 1)) {
            ogeler.getOrNull(i)?.let { if (MacDosyaMantik.kucukUygun(it)) vm.onizleIste(MacDosyaMantik.birlestir(klasor, it.ad)) }
        }
    }

    Column(Modifier.fillMaxSize().background(Color.Black).statusBarsPadding().navigationBarsPadding()) {
        GlassSurface(Modifier.fillMaxWidth().padding(Space.sm), shape = NabizShapes.group) {
            Row(Modifier.fillMaxWidth().padding(horizontal = Space.sm), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                Text(
                    t("Kapat"), style = NabizType.rowTitle, color = c.accent, maxLines = 1,
                    modifier = Modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).pressable { onClose() }.semantics { role = Role.Button }.wrapContentHeight().padding(horizontal = Space.xs),
                )
                Column(Modifier.weight(1f)) {
                    Text(o.ad, style = NabizType.rowTitle, color = c.text, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    Text(
                        listOfNotNull(o.boyut?.let { com.nabiz.android.ui.Format.bytes(it) }, tarihMetni(o.degisme), "${pager.currentPage + 1} / ${ogeler.size}").joinToString(" · "),
                        style = NabizType.caption, color = c.textSecondary, maxLines = 1,
                    )
                }
            }
        }
        HorizontalPager(pager, Modifier.fillMaxWidth().weight(1f), userScrollEnabled = olcek <= 1f, key = { ogeler[it].ad }) { i ->
            val oi = ogeler[i]
            val p = onizlemeler[MacDosyaMantik.birlestir(klasor, oi.ad)]
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val bmp = p?.bitmap
                when {
                    !MacDosyaMantik.kucukUygun(oi) -> Bilgi(t("Önizleme yok"), t("Bu dosya türü telefonda önizlenemiyor. Tam dosyayı indirebilirsiniz."))
                    bmp != null -> {
                        var yerelOlcek by remember { mutableFloatStateOf(1f) }
                        var kayma by remember { mutableStateOf(Offset.Zero) }
                        Image(
                            bmp, t("%1\$s önizlemesi. İki parmakla yakınlaştırın, çift dokunarak sıfırlayın", oi.ad),
                            Modifier.fillMaxSize()
                                .pointerInput(Unit) {
                                    detectTransformGestures { _, pan, zoom, _ ->
                                        yerelOlcek = (yerelOlcek * zoom).coerceIn(1f, 6f)
                                        kayma = if (yerelOlcek == 1f) Offset.Zero else kayma + pan
                                        if (i == pager.currentPage) olcek = yerelOlcek
                                    }
                                }
                                .pointerInput(Unit) {
                                    detectTapGestures(onDoubleTap = {
                                        yerelOlcek = if (yerelOlcek > 1f) 1f else 2.5f
                                        if (yerelOlcek == 1f) kayma = Offset.Zero
                                        if (i == pager.currentPage) olcek = yerelOlcek
                                    })
                                }
                                .graphicsLayer { scaleX = yerelOlcek; scaleY = yerelOlcek; translationX = kayma.x; translationY = kayma.y },
                            contentScale = ContentScale.Fit,
                        )
                    }
                    p?.hata != null -> {
                        val (b, m) = if (p.hata == "desteklenmiyor") t("Önizleme yok") to t("Mac bu dosya için önizleme üretemedi. Tam dosyayı indirebilirsiniz.") else macHata(p.hata, t("Telefondan Mac dosyalarına erişim"))
                        Bilgi(b, m)
                    }
                    else -> CircularProgressIndicator(color = c.accent)
                }
            }
        }
        val p = onizlemeler[yol]
        val tamDosya = (o.tur?.startsWith("image/") != true) || p?.sayfa != null
        if (not != null) Text(not!!, style = NabizType.caption, color = Color.White, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(horizontal = Space.lg))
        Row(Modifier.fillMaxWidth().padding(Space.lg), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
            SecondaryButton(t("Paylaş"), Modifier.weight(1f), enabled = p?.jpeg != null) {
                val b = p?.jpeg ?: return@SecondaryButton
                scope.launch { if (!paylas(ctx, o.ad, b)) not = t("Paylaşılamadı") }
            }
            PrimaryButton(if (tamDosya) t("Tam dosyayı indir") else t("İndir"), Modifier.weight(1f)) {
                not = if (vm.indirTek(yol)) t("İndirme başladı. İlerleme Aktar sekmesinde; bitince oradan açabilirsiniz.") else t("Mac'e bağlı değil")
            }
        }
    }
}

@Composable
private fun Bilgi(baslik: String, metin: String) {
    MacDurumKarti(baslik, metin, modifier = Modifier.widthIn(max = 560.dp).semantics { contentDescription = "$baslik. $metin" })
}

private fun tarihMetni(sn: Long): String? = if (sn <= 0) null else
    java.text.SimpleDateFormat("d MMM yyyy HH:mm", com.nabiz.android.dil.Ceviri.yerel).format(java.util.Date(sn * 1000))

/** Onizleme JPEG'ini gecici dosyaya yazip paylasim sayfasini acar (FileProvider `com.nabiz.android.onizleme`). */
private suspend fun paylas(ctx: Context, ad: String, jpeg: ByteArray): Boolean = try {
    val dosya = withContext(Dispatchers.IO) {
        val dir = java.io.File(ctx.cacheDir, "onizleme").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
        java.io.File(dir, ad.substringBeforeLast('.').replace(Regex("[^\\p{L}\\p{N} ._-]"), "_").take(80) + ".jpg").apply { writeBytes(jpeg) }
    }
    val uri = androidx.core.content.FileProvider.getUriForFile(ctx, com.nabiz.android.BuildConfig.APPLICATION_ID + ".onizleme", dosya)
    val i = Intent(Intent.ACTION_SEND).setType("image/jpeg").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    ctx.startActivity(Intent.createChooser(i, t("Paylaş")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    true
} catch (_: Exception) { false }
