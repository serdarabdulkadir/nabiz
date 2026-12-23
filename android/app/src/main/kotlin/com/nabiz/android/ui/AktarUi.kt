package com.nabiz.android.ui

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.t
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.runtime.key
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nabiz.android.aktar.AktarService
import com.nabiz.android.bulut.BulutOdaIzin
import com.nabiz.android.bulut.BulutOdaManager
import com.nabiz.android.aktar.AktarListe
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.nabiz.android.ui.theme.NabizGlass
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nabiz.android.R
import com.nabiz.android.aktar.AktarText
import com.nabiz.android.localsend.LsDevice
import com.nabiz.android.aktar.TransferInfo
import com.nabiz.android.aktar.TransferStatus
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkVia
import com.nabiz.android.peer.LinkState
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/**
 * Yuvarlak Mac avatari; `progress` (0..1) verilirse cevresinde ilerleme halkasi.
 * `bekliyor` (onay bekliyor / baglaniyor, bolum 22.0): izde ~60 derece, uclari solan vurgu yayi 1,6 sn/tur doner;
 * onay gelince yay o anki acisindan ilerleme degerine yayla gecer. Az harekette donme yok, yay %40-%100 nefes alir.
 */
@Composable
fun MacAvatar(size: Int, progress: Float?, modifier: Modifier = Modifier, icon: Int = R.drawable.ic_aktar_mac, bekliyor: Boolean = false) {
    val c = MaterialTheme.nabiz
    val reduced = reduceMotion()
    val halka = BeklemeHalkasi.durum(bekliyor, progress, reduced)
    Box(
        modifier.size(size.dp).semantics {
            if (progress != null && !bekliyor) progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo(progress, 0f..1f)
            else if (bekliyor) progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate
        },
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size((size - 10).dp).background(c.fill, CircleShape), contentAlignment = Alignment.Center) {
            androidx.compose.foundation.Image(
                painterResource(icon), null, Modifier.size((size / 2.4f).dp), colorFilter = ColorFilter.tint(c.text),
            )
        }
        if (halka.gorunur) {
            Canvas(Modifier.size(size.dp)) {
                val w = 4.dp.toPx()
                val inset = w / 2
                val s = Size(this.size.width - w, this.size.height - w)
                drawArc(c.track, 0f, 360f, false, Offset(inset, inset), s, style = Stroke(w))
                val sweep = halka.sweep
                if (sweep > 0.5f) {
                    if (halka.solan > 0.01f) {
                        // Uclari solan yay: baslangic acisina gore dondurulmus acisal gradyan.
                        val f = (sweep / 360f).coerceIn(0.01f, 1f)
                        val clear = c.accent.copy(alpha = 0f)
                        val mid = c.accent.copy(alpha = halka.alfa)
                        val ends = androidx.compose.ui.graphics.lerp(mid, clear, halka.solan)
                        rotate(halka.baslangic) {
                            drawArc(
                                androidx.compose.ui.graphics.Brush.sweepGradient(
                                    0f to ends, f / 2f to mid, f to ends, (f + 0.001f).coerceAtMost(1f) to clear,
                                ),
                                0f, sweep, false, Offset(inset, inset), s, style = Stroke(w, cap = StrokeCap.Round),
                            )
                        }
                    } else {
                        drawArc(c.accent.copy(alpha = halka.alfa), halka.baslangic, sweep, false, Offset(inset, inset), s, style = Stroke(w, cap = StrokeCap.Round))
                    }
                }
            }
        }
    }
}

/** LocalSend cihazinin avatar glifi (deviceType'a gore). */
fun lsIcon(deviceType: String?): Int = if (deviceType == "mobile") R.drawable.ic_aktar_telefon else R.drawable.ic_aktar_mac

/** Tek cihaz bileseni (Aktar sirasi, Paylas sayfasi, hedef secimi): 72 dp avatar + ad + tek kelimelik durum. */
@Composable
internal fun DeviceItem(name: String, sub: String, icon: Int, size: Int, progress: Float?, enabled: Boolean = true, bekliyor: Boolean = false, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Column(
        Modifier.width((size + 24).dp).pressable(0.96f, enabled) { onClick() }.semantics(mergeDescendants = true) { role = Role.Button }.padding(Space.xs),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Space.xs),
    ) {
        MacAvatar(size, progress, icon = icon, bekliyor = bekliyor)
        Text(name, style = NabizType.control.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = if (enabled) c.text else c.textTertiary, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        Text(sub, style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
    }
}

/** Paylas sayfasi: alttan acilan Apple vari sayfa. Arka plan dokunusu kapatir. */
@Composable
fun ShareSheet(
    count: Int, totalBytes: Long?, macName: String?, ready: Boolean, enabled: Boolean, sending: Boolean,
    onSend: () -> Unit, onRetry: () -> Unit, onDismiss: () -> Unit, note: String? = null,
    lsDevices: List<LsDevice> = emptyList(), onSendLs: (LsDevice) -> Unit = {}, sendingId: String? = null,
) {
    val c = MaterialTheme.nabiz
    Box(
        Modifier.fillMaxSize().clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onDismiss),
        contentAlignment = Alignment.BottomCenter,
    ) {
        // Alt sayfa: cam yuzey, ust koseler panel (34).
        // Alt sayfa SAYDAM DEGIL (kullanici istegi): opak cam zemin (glass.solid) uzerine cam tonu ve kenar.
        val sheetShape = RoundedCornerShape(topStart = NabizShape.panel, topEnd = NabizShape.panel)
        GlassSurface(
            Modifier.fillMaxWidth().padding(horizontal = Space.sm)
                .background(NabizGlass.solid, sheetShape)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { },
            shape = sheetShape,
        ) {
        Column(
            Modifier.fillMaxWidth()
                .navigationBarsPadding().padding(start = Space.lg, end = Space.lg, top = Space.sm, bottom = Space.xl),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(Space.xs),
        ) {
            Box(Modifier.width(36.dp).height(5.dp).background(c.track, CircleShape))
            Text(AktarText.shareTitle(count), style = NabizType.headline, color = c.text, modifier = Modifier.padding(top = Space.md).semantics { heading() })
            Text(AktarText.shareSub(totalBytes), style = NabizType.caption, color = c.textSecondary)
            if (note != null) Text(note, style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center, modifier = Modifier.padding(top = Space.xs))
            Box(Modifier.height(Space.md))
            val macOk = enabled && ready
            when {
                macOk || lsDevices.isNotEmpty() -> LazyRow(
                    Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.sm, Alignment.CenterHorizontally),
                ) {
                    if (macOk) item("mac") {
                        val mine = sending && sendingId == null
                        DeviceItem(macName ?: "Mac", if (mine) t("Bekliyor") else t("Hazır"), R.drawable.ic_aktar_mac, 72, null, !sending, bekliyor = mine, onClick = onSend)
                    }
                    items(lsDevices, key = { it.id }) { d ->
                        val mine = sending && sendingId == d.id
                        DeviceItem(d.alias, if (mine) t("Bekliyor") else lsDurum(d), lsIcon(d.info.deviceType), 72, null, !sending, bekliyor = mine) { onSendLs(d) }
                    }
                }
                !enabled -> Note(t("Aktar kapalı"), t("Nabız ayarlarından aç"))
                !ready -> {
                    Note(t("Mac bulunamadı"), t("Mac'te Nabız açık ve aynı Wi-Fi'de olmalı"))
                    SecondaryButton(t("Yeniden ara"), Modifier.padding(top = Space.sm).fillMaxWidth(), onClick = onRetry)
                }
                else -> Unit
            }
        }
        }
    }
}

@Composable
private fun Note(title: String, sub: String) {
    val c = MaterialTheme.nabiz
    Column(Modifier.padding(vertical = Space.sm), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, style = NabizType.rowTitle, color = c.text, textAlign = TextAlign.Center)
        Text(sub, style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center)
    }
}

/** Gonderim hedefi: Mac, LocalSend cihazi ya da izinli bagli tarayici (bulut oda). */
private sealed class Hedef {
    abstract val ad: String
    data class Mac(override val ad: String) : Hedef()
    data class Ls(val d: LsDevice) : Hedef() { override val ad: String get() = d.alias }
    data class Web(val cid: String, override val ad: String) : Hedef()
}

/** Cihaz sirasindaki tek oge: avatar + ad + tek kelimelik durum. */
private data class Cihaz(
    val key: String, val ad: String, val durum: String, val icon: Int,
    val progress: Float?, val bekliyor: Boolean, val enabled: Boolean, val hedef: Hedef,
)

/** Tek kelimelik durum: suren aktarimda yuzde, onay beklerken "Bekliyor". */
private fun aktarDurum(active: TransferInfo?, bekliyor: Boolean, bos: String): String = when {
    bekliyor -> t("Bekliyor")
    active != null -> Ceviri.yuzde(active.percent)
    else -> bos
}

/** LocalSend cihazinin tek kelimelik durumu. */
internal fun lsDurum(d: LsDevice): String = if (d.info.protocol == "https") t("Hazır") else t("Şifresiz")

/**
 * Ana ekran Aktar sekmesi (sade): ustte tek cihaz sirasi (Mac + LocalSend + bagli tarayicilar), ortada tek birincil
 * "Mac'e gonder", altta yalniz aktif aktarimlar + son 3. Kurulum (QR, LocalSend, uzak erisim) "+ Cihaz ekle" sayfasinda.
 */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun AktarTab(
    link: LinkState, enabled: Boolean, transfers: List<TransferInfo>, onPick: () -> Unit, onCancel: (String) -> Unit,
    onAccept: (String) -> Unit, onReject: (String) -> Unit,
    lsDevices: List<LsDevice> = emptyList(), onPickLs: (LsDevice) -> Unit = {}, onOpen: (TransferInfo) -> Unit = {},
    lsWarning: String? = null, @Suppress("UNUSED_PARAMETER") onPickMedia: () -> Unit = {}, onClear: () -> Unit = {}, onScan: () -> Unit = {},
) {
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    // Ayni etkinlik kapsaminda NabizRoot ile ayni ornek; bulut oda ve LocalSend durumu buradan okunur.
    val vm: MainViewModel = viewModel()
    val bulut by vm.bulutOda.collectAsStateWithLifecycle()
    val lsOn by vm.lsEnabled.collectAsStateWithLifecycle()
    val uzakOn by vm.uzakEnabled.collectAsStateWithLifecycle()

    var secim by remember { mutableStateOf<Hedef?>(null) }
    var medyaHedef by remember { mutableStateOf<Hedef?>(null) }
    var cihazEkle by rememberSaveable { mutableStateOf(false) }
    var tumu by rememberSaveable { mutableStateOf(false) }

    // Play surumu: Nabiz ici secici (READ_MEDIA izni) yok; fotograf / video sistem Photo Picker'indan secilir (izin istemez).
    var fotoHedef by remember { mutableStateOf<Hedef?>(null) }
    val fotoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { uris ->
        val h = fotoHedef
        fotoHedef = null
        if (h != null && uris.isNotEmpty()) when (h) {
            is Hedef.Mac -> AktarService.send(ctx, uris)
            is Hedef.Ls -> AktarService.sendLs(ctx, uris, h.d.id)
            is Hedef.Web -> vm.bulutSun(h.cid, uris)
        }
    }

    // Tarayiciya dosya sunmak icin sistem secicisi (Mac / LocalSend secicisi NabizRoot'ta).
    var webHedef by remember { mutableStateOf<String?>(null) }
    val webPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val t = webHedef
        webHedef = null
        if (t != null && uris.isNotEmpty()) vm.bulutSun(t, uris)
    }

    val ready = link.phase == LinkPhase.READY
    val macOk = ready && enabled
    val webler = bulut.istemciler.filter { it.izin == BulutOdaIzin.IZINLI && it.bagli }
    val webAdlar = bulut.istemciler.map { it.ad }.toSet()
    fun webMi(t: TransferInfo) = t.aid.startsWith(BulutOdaManager.GIDEN_ONEK) || (!t.ls && t.peer in webAdlar)
    val suren = transfers.filter { it.status == TransferStatus.ACTIVE }
    // Bolum 22.0: giden teklif onay bekliyor ya da veri baglantisi kuruluyor.
    val bekleyenler = transfers.filter { it.status == TransferStatus.WAITING || it.status == TransferStatus.CONNECTING }
    val macAktif = suren.firstOrNull { !it.ls && !webMi(it) }
    val macBekliyor = macAktif == null && bekleyenler.any { !it.ls && !webMi(it) }

    val macAdi = link.macName ?: "Mac"
    val cihazlar = buildList {
        add(Cihaz(
            "mac", macAdi,
            when {
                !enabled -> t("Kapalı")
                macBekliyor || macAktif != null -> aktarDurum(macAktif, macBekliyor, "")
                ready -> if (link.via == LinkVia.RELAY) t("Uzak") else t("Hazır")
                link.reason == com.nabiz.android.peer.LinkReason.SLEEPING -> t("Uykuda")
                link.phase == LinkPhase.CONNECTING || link.phase == LinkPhase.AWAIT_SAS -> t("Bağlanıyor")
                else -> t("Çevrimdışı")
            },
            R.drawable.ic_aktar_mac, macAktif?.let { it.percent / 100f }, macBekliyor, macOk, Hedef.Mac(macAdi),
        ))
        lsDevices.forEach { d ->
            val a = suren.firstOrNull { it.ls && it.peer == d.alias }
            val b = a == null && bekleyenler.any { it.ls && it.peer == d.alias }
            add(Cihaz("ls-" + d.id, d.alias, aktarDurum(a, b, lsDurum(d)), lsIcon(d.info.deviceType), a?.let { it.percent / 100f }, b, true, Hedef.Ls(d)))
        }
        webler.forEach { w ->
            val a = suren.firstOrNull { it.aid.startsWith(BulutOdaManager.GIDEN_ONEK + w.cid + "-") || (!it.ls && it.peer == w.ad) }
            add(Cihaz("web-" + w.cid, w.ad, aktarDurum(a, false, t("Tarayıcı")), baloncukIcon(w.glif), a?.let { it.percent / 100f }, false, true, Hedef.Web(w.cid, w.ad)))
        }
    }
    // Varsayilan hedef Mac; Mac hazir degilse ilk kullanilabilir cihaz.
    val varsayilan = cihazlar.firstOrNull { it.enabled }

    // Ana gorunumde yalniz sorun varsa tek satir.
    val uyari = when {
        !enabled -> t("Aktar kapalı: Ayarlar'dan aç")
        lsWarning != null -> lsWarning
        !ready && cihazlar.size == 1 -> reasonText(link.reason, link.peerVersion) ?: t("Mac bulunamadı")
        else -> null
    }
    val izinBekleyen = bulut.istemciler.filter { it.izin == BulutOdaIzin.BEKLIYOR }

    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                Box(Modifier.weight(1f)) { SectionLabel(t("Cihazlar")) }
                MetinDugme(t("+ Cihaz ekle")) { cihazEkle = true }
            }
            GlassSurface(Modifier.fillMaxWidth()) { Column(
                Modifier.fillMaxWidth().padding(vertical = Space.lg, horizontal = Space.md),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Space.md),
            ) {
                LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.sm, Alignment.CenterHorizontally)) {
                    items(cihazlar, key = { it.key }) { d ->
                        DeviceItem(d.ad, d.durum, d.icon, 72, d.progress, d.enabled, bekliyor = d.bekliyor) { secim = d.hedef }
                    }
                }
                val etiket = when (val h = varsayilan?.hedef) {
                    null, is Hedef.Mac -> t("Mac'e gönder")
                    else -> t("Gönder · %1\$s", h.ad)
                }
                PrimaryButton(etiket, Modifier.fillMaxWidth().padding(horizontal = Space.sm), enabled = varsayilan != null) { secim = varsayilan?.hedef }
                if (uyari != null) Text(
                    uyari, style = NabizType.caption, color = c.warn, textAlign = TextAlign.Center, maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 32.dp).pressable(0.98f) { cihazEkle = true }.wrapContentHeight().padding(horizontal = Space.sm),
                )
            } }
            izinBekleyen.forEach { i ->
                GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
                    Row(Modifier.fillMaxWidth().padding(start = Space.lg, end = Space.sm), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.xs)) {
                        Text(t("%1\$s bağlanmak istiyor", i.ad), style = NabizType.rowTitle, color = c.text, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                        PillAction(t("Reddet")) { vm.bulutIzin(i.cid, false) }
                        KabulDugme(t("İzin ver")) { vm.bulutIzin(i.cid, true) }
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                Box(Modifier.weight(1f)) { SectionLabel(t("Son aktarımlar")) }
                if (transfers.isNotEmpty()) MetinDugme(t("Tümü")) { tumu = true }
            }
            val gorunen = AktarListe.gorunen(transfers, false)
            GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
                if (gorunen.isEmpty()) {
                    Text(t("Henüz aktarım yok"), style = NabizType.body, color = c.textSecondary, modifier = Modifier.padding(Space.lg))
                } else Column(Modifier.fillMaxWidth().animateContentSize(Motion.spring())) {
                    gorunen.forEachIndexed { i, t ->
                        key(t.aid) {
                            if (i > 0) Ayrac()
                            KisaSatir(t, onCancel, onAccept, onReject, onOpen)
                        }
                    }
                }
            }
        }
    }

    secim?.let { h ->
        NabizSheet(onDismiss = { secim = null }) {
            Text(h.ad, style = NabizType.headline, color = c.text, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().semantics { heading() })
            Text(t("Ne gönderilsin?"), style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            Box(Modifier.height(Space.xs))
            GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) { Column(Modifier.fillMaxWidth()) {
                if (com.nabiz.android.Surum.medyaIzniVar) {
                    SecimSatiri(t("Fotoğraf ve video"), t("Nabız seçicisi · orijinal kalite")) { secim = null; medyaHedef = h }
                } else {
                    SecimSatiri(t("Fotoğraf ve video"), t("Sistem fotoğraf seçicisi")) {
                        secim = null
                        fotoHedef = h
                        fotoPicker.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                    }
                }
                Ayrac()
                SecimSatiri(t("Dosya"), t("Sistem seçicisi")) {
                    secim = null
                    when (h) {
                        is Hedef.Mac -> onPick()
                        is Hedef.Ls -> onPickLs(h.d)
                        is Hedef.Web -> { webHedef = h.cid; webPicker.launch(arrayOf("*/*")) }
                    }
                }
                // Bolum 22.2: belgeyi telefonla tara, PDF olarak Mac'e gider (yalniz Mac hedefi).
                if (h is Hedef.Mac) {
                    Ayrac()
                    SecimSatiri(t("Belge tara"), t("PDF olarak Mac'e")) { secim = null; onScan() }
                }
            } }
        }
    }

    medyaHedef?.let { h ->
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { medyaHedef = null },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
        ) {
            Box(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding()) {
                MediaPicker(
                    onClose = { medyaHedef = null },
                    onSend = { uris ->
                        medyaHedef = null
                        when (h) {
                            is Hedef.Mac -> AktarService.send(ctx, uris)
                            is Hedef.Ls -> AktarService.sendLs(ctx, uris, h.d.id)
                            is Hedef.Web -> vm.bulutSun(h.cid, uris)
                        }
                    },
                    macName = macAdi, macReady = macOk,
                )
            }
        }
    }

    if (cihazEkle) NabizSheet(onDismiss = { cihazEkle = false }) {
        Text(t("Cihaz ekle"), style = NabizType.headline, color = c.text, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().semantics { heading() })
        SectionLabel("Mac")
        GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) { Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
            Text(
                when {
                    !enabled -> t("Aktar kapalı: Ayarlar'dan aç")
                    ready -> t("%1\$s bağlı · dosya göndermeye hazır", macAdi)
                    else -> reasonText(link.reason, link.peerVersion) ?: t("Mac bulunamadı")
                },
                style = NabizType.rowTitle, color = c.text,
            )
            if (!ready) Text(t("Mac'te Nabız açık ve aynı Wi-Fi'de olmalı"), style = NabizType.caption, color = c.textSecondary)
            if (!ready) SecondaryButton(t("Yeniden ara"), Modifier.padding(top = Space.sm).fillMaxWidth()) { vm.rescan() }
        } }
        SectionLabel(t("Tarayıcıdan bağlan"))
        BulutOdaPanel(bulut, vm::bulutBaslat, vm::bulutDurdur, vm::bulutIzin, vm::bulutUnut) { cid -> webHedef = cid; webPicker.launch(arrayOf("*/*")) }
        SectionLabel("LocalSend")
        GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) { Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
            Text(
                if (!lsOn) t("Kapalı") else if (lsDevices.isEmpty()) t("Açık · cihaz bulunamadı") else t("Açık · %1\$s cihaz", lsDevices.size),
                style = NabizType.rowTitle, color = c.text,
            )
            Text(
                if (lsOn) t("LocalSend uygulaması açık cihazlar aynı Wi-Fi'de görünür.") else t("Ayarlar > Bağlantı'dan açılır."),
                style = NabizType.caption, color = c.textSecondary,
            )
            if (lsOn && lsWarning != null) Text(lsWarning, style = NabizType.caption, color = c.warn)
            if (lsOn) SecondaryButton(t("Yeniden ara"), Modifier.padding(top = Space.sm).fillMaxWidth()) { vm.lsAnnounce() }
        } }
        SectionLabel(t("Uzak erişim"))
        GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) { Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
            Text(if (uzakOn) t("Açık") else t("Kapalı"), style = NabizType.rowTitle, color = c.text)
            Text(
                when {
                    ready && link.via == LinkVia.RELAY -> t("Şu an uzaktan bağlı · internet hızı")
                    uzakOn -> t("Aynı ağda değilken Mac'e internet üzerinden bağlanılır.")
                    else -> t("Ayarlar > Bağlantı'dan açılır.")
                },
                style = NabizType.caption, color = c.textSecondary,
            )
        } }
    }

    if (tumu) NabizSheet(onDismiss = { tumu = false }) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(t("Aktarımlar"), style = NabizType.headline, color = c.text, modifier = Modifier.weight(1f).padding(start = Space.sm).semantics { heading() })
            if (AktarListe.gecmisSayisi(transfers) > 0) MetinDugme(t("Temizle")) { onClear() }
        }
        val hepsi = AktarListe.gorunen(transfers, true)
        GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
            if (hepsi.isEmpty()) {
                Text(t("Henüz aktarım yok"), style = NabizType.body, color = c.textSecondary, modifier = Modifier.padding(Space.lg))
            } else Column(Modifier.fillMaxWidth().animateContentSize(Motion.spring())) {
                hepsi.forEachIndexed { i, t ->
                    // Kararli kimlik: yeni aktarim basa eklenince satir durumlari (ilerleme animasyonu) kaymaz.
                    key(t.aid) {
                        if (i > 0) Ayrac()
                        TransferRow(t, onCancel, onAccept, onReject, onOpen)
                    }
                }
            }
        }
    }
}

/** Alttan acilan opak cam sayfa (Material3 ModalBottomSheet); genis ekranda en cok 640 dp, icerik kayar. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun NabizSheet(onDismiss: () -> Unit, content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit) {
    val c = MaterialTheme.nabiz
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetMaxWidth = 640.dp,
        shape = RoundedCornerShape(topStart = NabizShape.panel, topEnd = NabizShape.panel),
        containerColor = NabizGlass.solid, contentColor = c.text,
        dragHandle = { Box(Modifier.padding(top = Space.sm).width(36.dp).height(5.dp).background(c.track, CircleShape)) },
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = Space.lg, end = Space.lg, top = Space.md, bottom = Space.xl),
            verticalArrangement = Arrangement.spacedBy(Space.sm),
            content = content,
        )
    }
}

@Composable
private fun MetinDugme(text: String, onClick: () -> Unit) {
    Text(
        text, style = NabizType.rowTitle, color = MaterialTheme.nabiz.accent,
        modifier = Modifier.heightIn(min = 48.dp).pressable(onClick = onClick).semantics { role = Role.Button }.wrapContentHeight().padding(horizontal = Space.md),
    )
}

@Composable
private fun Ayrac() {
    Box(Modifier.fillMaxWidth().padding(start = Space.lg).height(1.dp).background(MaterialTheme.nabiz.separator))
}

@Composable
private fun SecimSatiri(title: String, sub: String, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Column(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).pressable(0.98f, onClick = onClick).semantics(mergeDescendants = true) { role = Role.Button }
            .padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(title, style = NabizType.rowTitle, color = c.text)
        Text(sub, style = NabizType.caption, color = c.textSecondary)
    }
}

/** Accent kapsul onay dugmesi ("Kabul et" / "Izin ver"), 48 dp dokunma alani. */
@Composable
private fun KabulDugme(text: String, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Box(Modifier.heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
        Text(
            text, style = NabizType.control.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = c.onAccent, maxLines = 1,
            modifier = Modifier.background(c.accent, CircleShape).pressable(onClick = onClick).semantics { role = Role.Button }
                .padding(horizontal = Space.md, vertical = Space.sm),
        )
    }
}

/** Ana gorunumde tek satirlik aktarim: ad + kisa durum (ya da Kabul / Iptal); suren aktarimda alt kenarda ince ilerleme. */
@Composable
private fun KisaSatir(t: TransferInfo, onCancel: (String) -> Unit, onAccept: (String) -> Unit, onReject: (String) -> Unit, onOpen: (TransferInfo) -> Unit) {
    val c = MaterialTheme.nabiz
    val openable = t.status == TransferStatus.DONE && t.dir == com.nabiz.android.aktar.TransferDir.IN && t.locations.isNotEmpty()
    Column(Modifier.fillMaxWidth().then(if (openable) Modifier.pressable(0.98f) { onOpen(t) } else Modifier)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(start = Space.lg, end = Space.sm),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            Text(
                (if (t.dir == com.nabiz.android.aktar.TransferDir.IN) "↓ " else "↑ ") + t.title,
                style = NabizType.rowTitle, color = c.text, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
            )
            when {
                t.status == TransferStatus.OFFERED -> {
                    PillAction(t("Reddet")) { onReject(t.aid) }
                    KabulDugme(t("Kabul et")) { onAccept(t.aid) }
                }
                t.running -> {
                    Text(if (t.status == TransferStatus.ACTIVE) Ceviri.yuzde(t.percent) else AktarText.statusLabel(t.status), style = NabizType.caption, color = c.textSecondary, maxLines = 1)
                    PillAction(t("İptal")) { onCancel(t.aid) }
                }
                // Basari rengi yalniz onay simgesi + metinle.
                else -> Text(
                    (if (t.status == TransferStatus.DONE) "✓ " else "") + AktarText.statusLabel(t.status), style = NabizType.caption, maxLines = 1,
                    color = when (t.status) { TransferStatus.DONE -> c.good; TransferStatus.FAILED -> c.bad; else -> c.textSecondary },
                    modifier = Modifier.padding(end = Space.sm),
                )
            }
        }
        if (t.status == TransferStatus.ACTIVE) {
            val f by animateFloatAsState(t.percent / 100f, com.nabiz.android.ui.theme.NabizMotion.ring(), label = "kp")
            Box(Modifier.fillMaxWidth().padding(horizontal = Space.lg).height(2.dp).background(c.track, CircleShape).semantics { progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo(f, 0f..1f) }) {
                Box(Modifier.fillMaxWidth(f).height(2.dp).background(c.accent, CircleShape))
            }
        }
    }
}

@Composable
private fun TransferRow(t: TransferInfo, onCancel: (String) -> Unit, onAccept: (String) -> Unit, onReject: (String) -> Unit, onOpen: (TransferInfo) -> Unit) {
    val c = MaterialTheme.nabiz
    val openable = t.status == TransferStatus.DONE && t.dir == com.nabiz.android.aktar.TransferDir.IN && t.locations.isNotEmpty()
    Column(
        Modifier.fillMaxWidth().then(if (openable) Modifier.pressable(0.98f) { onOpen(t) } else Modifier)
            .heightIn(min = 52.dp).padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(Space.xs),
    ) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(t.title, style = NabizType.rowTitle, color = c.text, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Text(AktarText.subtitle(t), style = NabizType.caption, color = c.textSecondary, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            }
            when {
                t.status == TransferStatus.OFFERED -> Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                    PillAction(t("Reddet")) { onReject(t.aid) }
                    Box(Modifier.heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
                        Text(
                            t("Kabul et"), style = NabizType.control.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = c.onAccent,
                            modifier = Modifier.background(c.accent, CircleShape).pressable { onAccept(t.aid) }.semantics { role = Role.Button }
                                .padding(horizontal = Space.md, vertical = Space.sm),
                        )
                    }
                }
                t.running -> PillAction(t("İptal")) { onCancel(t.aid) }
                // Basari rengi yalniz onay simgesi + metinle.
                else -> Text(
                    (if (t.status == TransferStatus.DONE) "✓ " else "") + AktarText.statusLabel(t.status), style = NabizType.caption,
                    color = when (t.status) { TransferStatus.DONE -> c.good; TransferStatus.FAILED -> c.bad; else -> c.textSecondary },
                )
            }
        }
        AnimatedVisibility(t.status == TransferStatus.ACTIVE) {
            val f by animateFloatAsState(t.percent / 100f, com.nabiz.android.ui.theme.NabizMotion.ring(), label = "tp")
            Box(Modifier.fillMaxWidth().height(4.dp).background(c.track, CircleShape).semantics { progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo(f, 0f..1f) }) {
                Box(Modifier.fillMaxWidth(f).height(4.dp).background(c.accent, CircleShape))
            }
        }
    }
}
