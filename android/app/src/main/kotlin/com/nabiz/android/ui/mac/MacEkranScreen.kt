package com.nabiz.android.ui.mac

import com.nabiz.android.dil.t
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.graphics.BitmapFactory
import android.os.Build
import android.provider.MediaStore
import android.util.Base64
import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.nabiz.android.NabizApp
import com.nabiz.android.peer.EkranGoruntu
import com.nabiz.android.peer.EkranIste
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.ui.GlassSurface
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.NabizSwitch
import com.nabiz.android.ui.PillAction
import com.nabiz.android.ui.kumanda.DeltaBirlestirici
import com.nabiz.android.ui.kumanda.DokunusKurali
import com.nabiz.android.ui.kumanda.Klavye
import com.nabiz.android.ui.kumanda.KumandaKurali
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.max

// docs/protokol.md bolum 23.3: Mac ekranini telefonda gor. Tam ekran (sistem cubuklari gizli, yatay donus serbest).
// Duzeltme spesifikasyonu A: "Kumanda" acikken dokun = o noktaya tikla, uzun bas = sag tik, surukle, iki parmak kaydir, klavye.

private tailrec fun Context.aktivite(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.aktivite()
    else -> null
}

/** Ekran acikken tam ekran + serbest donus; kapaninca onceki hal geri gelir. */
@Composable
private fun TamEkran() {
    val ctx = LocalContext.current
    val view = LocalView.current
    DisposableEffect(Unit) {
        val act = ctx.aktivite()
        val win = act?.window
        val eskiYon = act?.requestedOrientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        val ctl = win?.let { WindowCompat.getInsetsController(it, view) }
        ctl?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        ctl?.hide(WindowInsetsCompat.Type.systemBars())
        act?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_USER
        onDispose {
            ctl?.show(WindowInsetsCompat.Type.systemBars())
            act?.requestedOrientation = eskiYon
        }
    }
}

@Composable
fun MacEkranScreen(onClose: () -> Unit, onKumanda: () -> Unit) {
    val ctx = LocalContext.current
    val app = ctx.applicationContext as NabizApp
    val view = LocalView.current
    val link by app.client.state.collectAsStateWithLifecycle()
    val izin by app.client.kumandaIzin.collectAsStateWithLifecycle()
    val bagli = link.phase == LinkPhase.READY
    var kare by remember { mutableStateOf<ImageBitmap?>(null) }
    var jpeg by remember { mutableStateOf<ByteArray?>(null) }
    var zaman by remember { mutableLongStateOf(0L) }
    var yukleniyor by remember { mutableStateOf(false) }
    var istekAt by remember { mutableLongStateOf(0L) }
    var hata by remember { mutableStateOf<String?>(null) }
    var canli by rememberSaveable { mutableStateOf(false) }
    var kumanda by rememberSaveable { mutableStateOf(false) }
    var klavye by rememberSaveable { mutableStateOf(false) }
    var cubuk by rememberSaveable { mutableStateOf(true) }
    var not by remember { mutableStateOf<String?>(null) }
    var olcek by remember { mutableFloatStateOf(1f) }
    var kayma by remember { mutableStateOf(Offset.Zero) }
    var surukluyor by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val en = (ctx.resources.displayMetrics.widthPixels.coerceAtLeast(ctx.resources.displayMetrics.heightPixels) * 1.5f).toInt().coerceIn(320, 2560)
    TamEkran()

    LaunchedEffect(Unit) {
        app.client.dalga3b.collect { (_, m) ->
            if (m is EkranGoruntu) {
                val b = withContext(Dispatchers.Default) { try { Base64.decode(m.jpeg, Base64.DEFAULT) } catch (_: Exception) { null } }
                val bmp = b?.let { withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } }
                if (bmp != null) { kare = bmp; jpeg = b; zaman = m.zaman; hata = null }
                yukleniyor = false
            }
        }
    }
    LaunchedEffect(Unit) { app.client.hatalar.collect { (_, e) -> if (e.mesaj == "ekran" || e.kod == "mesgul" || e.kod == "cok_buyuk") { hata = e.kod; yukleniyor = false } } }
    fun yenile() {
        if (!bagli) { hata = "bagli_degil"; return }
        // Yanit beklenirken ust uste istek yok; 10 sn'de yanit gelmezse yeniden istenebilir.
        if (yukleniyor && System.currentTimeMillis() - istekAt < 10_000) return
        yukleniyor = true; istekAt = System.currentTimeMillis()
        app.client.hedef?.let { app.client.send(it, EkranIste(en, if (kumanda) 0.6 else 0.7, app.client.newRequestId())) }
        scope.launch { delay(10_000); if (yukleniyor && System.currentTimeMillis() - istekAt >= 10_000) { yukleniyor = false; if (kare == null) hata = "zaman_asimi" } }
    }
    LaunchedEffect(bagli) { if (bagli && kare == null) yenile() }
    // Canli: 2 sn; kumanda modunda 1 sn (spesifikasyon A).
    LaunchedEffect(canli, kumanda, bagli) {
        if ((!canli && !kumanda) || !bagli) return@LaunchedEffect
        val aralik = if (kumanda) 1_000L else 2_000L
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { while (true) { yenile(); delay(aralik) } }
    }
    // Mac kilitli ya da kumanda Mac'te kapaliyken dokunmatik mod olay yollamaz; jestler goruntu moduna doner.
    val engel = KumandaKurali.engel(bagli, izin, link.via, link.macState?.kilitli == true)
    val send: (PeerMessage) -> Unit = { m -> if (engel == null) app.client.hedef?.let { app.client.send(it, m) } }
    val sendNow by rememberUpdatedState(send)
    /** Tiklamadan hemen sonra ek yenileme (degisiklik aninda gorunsun). */
    fun sonraYenile() { scope.launch { delay(350); yenile() } }
    LaunchedEffect(kumanda) { if (kumanda) { olcek = 1f; kayma = Offset.Zero; cubuk = true } else klavye = false }
    BackHandler { if (klavye) klavye = false else if (kumanda) kumanda = false else onClose() }
    val c = MaterialTheme.nabiz

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        val k = kare
        val h = hata
        if (k == null) {
            Box(Modifier.fillMaxSize().background(c.bg).windowInsetsPadding(WindowInsets.displayCutout).padding(top = 72.dp), contentAlignment = Alignment.TopCenter) {
                if (h != null) { val (b, m) = macHata(h, t("Telefondan Mac ekranını görme")); MacDurumKarti(b, m, { yenile() }) }
                else MacDurumKarti(if (yukleniyor) t("Görüntü alınıyor") else t("Görüntü yok"), if (yukleniyor) t("Mac ekranı birkaç saniye içinde gelir.") else t("Yenilemek için dokunun."), if (yukleniyor) null else ({ yenile() }))
            }
        } else {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val kutuEn = constraints.maxWidth.toFloat()
                val kutuBoy = constraints.maxHeight.toFloat()
                val alan = GoruntuAlani.sigdir(kutuEn, kutuBoy, k.width.toFloat(), k.height.toFloat())
                val alanNow by rememberUpdatedState(alan)
                fun nokta(p: Offset) = alanNow.normalize(p.x, p.y, kutuEn, kutuBoy, olcek, kayma.x, kayma.y)
                val delta = remember { DeltaBirlestirici(60) }
                val konum = remember { KonumBirlestirici(60) }
                LaunchedEffect(kumanda) {
                    if (!kumanda) return@LaunchedEffect
                    while (true) withFrameMillis { t ->
                        delta.bosalt(t).forEach { sendNow(it) }
                        konum.bosalt(t, basili = true)?.let { sendNow(it) }
                    }
                }
                val jestler = if (kumanda && engel == null) Modifier.pointerInput(kutuEn, kutuBoy) {
                    var sonDokunus = 0L
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val t0 = down.uptimeMillis
                        val ilk = down.position
                        var son = ilk
                        var sonT = t0
                        var enCokParmak = 1
                        var yol = 0f
                        var uzun = false
                        var surukle = false
                        var oncekiSayi = 1
                        while (true) {
                            val kalan = DokunusKurali.UZUN_BAS_MS - (sonT - t0)
                            val ev = if (!uzun && !surukle && enCokParmak == 1 && yol <= DokunusKurali.DOKUN_MAKS_YOL && kalan > 0) {
                                withTimeoutOrNull(kalan) { awaitPointerEvent() }
                            } else awaitPointerEvent()
                            if (ev == null) {
                                // Kipirdamadan uzun basildi: o noktada sag tik.
                                uzun = true; sonT = t0 + DokunusKurali.UZUN_BAS_MS
                                nokta(ilk)?.let { (x, y) -> view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); sendNow(MutlakEsleme.uzunBas(x, y)); sonraYenile() }
                                continue
                            }
                            val basili = ev.changes.filter { it.pressed }
                            sonT = ev.changes.maxOf { it.uptimeMillis }
                            enCokParmak = max(enCokParmak, basili.size)
                            if (basili.isNotEmpty() && basili.size == oncekiSayi) {
                                if (basili.size >= 2) {
                                    var dx = 0f; var dy = 0f
                                    basili.forEach { dx += it.position.x - it.previousPosition.x; dy += it.position.y - it.previousPosition.y }
                                    yol += kotlin.math.hypot(dx, dy) / basili.size
                                    val px = 1f / density
                                    delta.kaydir(dx / basili.size * px, dy / basili.size * px)
                                } else {
                                    val p = basili[0].position
                                    yol += (p - basili[0].previousPosition).getDistance()
                                    son = p
                                    if (!uzun && enCokParmak == 1 && yol > DokunusKurali.DOKUN_MAKS_YOL) {
                                        if (!surukle) {
                                            surukle = true; surukluyor = true
                                            nokta(ilk)?.let { (x, y) -> sendNow(MutlakEsleme.surukleBasla(x, y)) }
                                        }
                                        nokta(p)?.let { (x, y) -> konum.tasi(x, y) }
                                    }
                                }
                            }
                            oncekiSayi = basili.size
                            ev.changes.forEach { it.consume() }
                            if (basili.isEmpty()) break
                        }
                        if (surukle) {
                            konum.kalan(basili = true)?.let { sendNow(it) }
                            val (x, y) = nokta(son) ?: nokta(ilk) ?: (0.5 to 0.5)
                            sendNow(MutlakEsleme.surukleBitir(x, y)); surukluyor = false; sonraYenile()
                        } else if (!uzun && enCokParmak == 1 && DokunusKurali.dokunusMu(sonT - t0, yol)) {
                            nokta(ilk)?.let { (x, y) ->
                                view.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
                                if (t0 - sonDokunus <= DokunusKurali.CIFT_ARALIK_MS) { sendNow(MutlakEsleme.ciftDokun(x, y)); sonDokunus = 0L }
                                else { sendNow(MutlakEsleme.dokun(x, y)); sonDokunus = sonT }
                                sonraYenile()
                            }
                        }
                    }
                } else Modifier
                    .pointerInput(Unit) {
                        detectTransformGestures { _, pan, zoom, _ ->
                            olcek = (olcek * zoom).coerceIn(1f, 6f)
                            kayma = if (olcek == 1f) Offset.Zero else kayma + pan
                        }
                    }
                    .pointerInput(Unit) {
                        detectTapGestures(
                            onTap = { cubuk = !cubuk },
                            onDoubleTap = { if (olcek > 1f) { olcek = 1f; kayma = Offset.Zero } else olcek = 2.5f },
                        )
                    }
                Box(
                    Modifier.fillMaxSize().then(jestler).semantics {
                        contentDescription = if (kumanda) t("Mac ekranı, kumanda açık. Dokun: o noktaya tıkla, uzun bas: sağ tık, sürükle, iki parmakla kaydır.")
                        else t("Mac ekranı görüntüsü. İki parmakla yakınlaştırın, çift dokunarak sıfırlayın.")
                        if (kumanda) customActions = listOf(
                            CustomAccessibilityAction(t("Ortaya tıkla")) { sendNow(MutlakEsleme.dokun(0.5, 0.5)); sonraYenile(); true },
                        )
                    },
                    contentAlignment = Alignment.Center,
                ) {
                    Image(
                        k, null, Modifier.fillMaxSize().graphicsLayer { scaleX = olcek; scaleY = olcek; translationX = kayma.x; translationY = kayma.y },
                        contentScale = ContentScale.Fit,
                    )
                }
            }
        }

        // Ust cubuk: cam kapsul (Kapat, baslik, Canli, Kumanda, Kaydet). Goruntu modunda tek dokunusla gizlenir.
        AnimatedVisibility(cubuk || k == null, Modifier.align(Alignment.TopCenter), enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.displayCutout).padding(Space.sm), contentAlignment = Alignment.TopCenter) {
                GlassSurface(Modifier.widthIn(max = 720.dp).fillMaxWidth(), shape = NabizShapes.group) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = Space.sm),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.xs),
                    ) {
                        Text(
                            t("Kapat"), style = NabizType.rowTitle, color = c.accent, maxLines = 1,
                            modifier = Modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).pressable { onClose() }.semantics { role = Role.Button }.wrapContentHeight().padding(horizontal = Space.xs),
                        )
                        Column(Modifier.weight(1f)) {
                            Text(t("Mac ekranı"), style = NabizType.rowTitle, color = c.text, maxLines = 1)
                            Text(
                                when {
                                    surukluyor -> t("Sürükleniyor")
                                    zaman > 0 -> java.text.SimpleDateFormat("HH:mm:ss", com.nabiz.android.dil.Ceviri.yerel).format(java.util.Date(zaman * 1000))
                                    else -> link.macName ?: "Mac"
                                },
                                style = NabizType.caption, color = c.textSecondary, maxLines = 1,
                            )
                        }
                        if (!kumanda) {
                            Text(t("Canlı"), style = NabizType.control, color = c.text, maxLines = 1)
                            NabizSwitch(canli, { canli = it }, Modifier.semantics { contentDescription = t("Canlı: 2 saniyede bir yenile") })
                            PillAction(t("Kaydet"), enabled = jpeg != null) {
                                val b = jpeg ?: return@PillAction
                                scope.launch { not = if (withContext(Dispatchers.IO) { galeriyeKaydet(ctx, b) }) t("Galeriye kaydedildi") else t("Kaydedilemedi"); delay(2_500); not = null }
                            }
                        }
                        PillAction(if (kumanda) t("Kumandayı kapat") else t("Kumanda"), enabled = bagli) {
                            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); kumanda = !kumanda
                        }
                    }
                }
            }
        }

        // Alt: kumanda modunda izin uyarisi, klavye ve touchpad'e gecis.
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().imePadding().windowInsetsPadding(WindowInsets.displayCutout).padding(Space.sm),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Space.xs),
        ) {
            val n = not
            if (n != null) Text(n, style = NabizType.caption, color = Color.White, modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), NabizShapes.control).padding(horizontal = Space.md, vertical = Space.xs))
            if (kumanda) {
                val e = engel
                if (e != null) MacDurumKarti(e.baslik, e.metin, modifier = Modifier.widthIn(max = 560.dp))
                else GlassSurface(Modifier.widthIn(max = 720.dp).fillMaxWidth(), shape = NabizShapes.group) {
                    if (klavye) {
                        Column(Modifier.fillMaxWidth().padding(Space.sm), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
                            Klavye(send)
                        }
                    } else {
                        Row(Modifier.fillMaxWidth().padding(horizontal = Space.sm), horizontalArrangement = Arrangement.spacedBy(Space.xs), verticalAlignment = Alignment.CenterVertically) {
                            Text(t("Dokun: tıkla · uzun bas: sağ tık"), style = NabizType.caption, color = c.textSecondary, maxLines = 1, modifier = Modifier.weight(1f))
                            PillAction(t("Klavye")) { klavye = true }
                            PillAction("Touchpad") { onKumanda() }
                        }
                    }
                }
            }
        }
    }
}

/** Pictures/Nabiz altina JPEG (Android 10+ MediaStore; eskide yalniz MediaStore insert). */
private fun galeriyeKaydet(ctx: Context, jpeg: ByteArray): Boolean = try {
    val cv = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, "Mac ekranı ${java.text.SimpleDateFormat("yyyy-MM-dd HH.mm.ss", java.util.Locale.US).format(java.util.Date())}.jpg")
        put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
        if (Build.VERSION.SDK_INT >= 29) { put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Nabız"); put(MediaStore.Images.Media.IS_PENDING, 1) }
    }
    val r = ctx.contentResolver
    val uri = r.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv)
    if (uri == null) false else {
        r.openOutputStream(uri)?.use { it.write(jpeg) }
        if (Build.VERSION.SDK_INT >= 29) r.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        true
    }
} catch (_: Exception) { false }
