@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.nabiz.android.ui

import com.nabiz.android.dil.t
import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.alerts.AlertRule
import com.nabiz.android.alerts.AlertStore
import com.nabiz.android.alerts.RuleConfig
import com.nabiz.android.alerts.Subject
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkState
import com.nabiz.android.phone.ShareKey
import com.nabiz.android.yedek.BackupRules
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.delay

/** Aramadan secilen satir: capasi gorunur alana kaydirilir ve kisa sure vurgulanir. */
private val LocalSettingFocus = compositionLocalOf<MutableState<String?>> { mutableStateOf(null) }

/** Iki bolmeli (liste + ayrinti) duzene gecis genisligi. */
private val WIDE = 720.dp

@Composable
fun SettingsScreen(vm: MainViewModel, pinnedName: String?, link: LinkState, onUnpair: () -> Unit, onBack: () -> Unit, onQr: () -> Unit = {}) {
    val ctx = LocalContext.current
    var confirm by remember { mutableStateOf(false) }
    val share by vm.shareFlags.collectAsStateWithLifecycle()
    val grants by vm.systemGrants.collectAsStateWithLifecycle()
    var pendingKey by remember { mutableStateOf<ShareKey?>(null) }
    var deniedKey by remember { mutableStateOf<ShareKey?>(null) }
    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { _ ->
        val key = pendingKey
        pendingKey = null
        if (key != null) {
            // Arama kaydi izni (gelen numara) istenir ama zorunlu degil; zorunlu izinler `requiredPermissions`.
            if (requiredPermissions(key).all { ContextCompat.checkSelfPermission(ctx, it) == PackageManager.PERMISSION_GRANTED }) { deniedKey = null; vm.setShare(key, true) } else deniedKey = key
            vm.refreshShare()
        }
    }
    var overlayOk by remember { mutableStateOf(android.provider.Settings.canDrawOverlays(ctx)) }
    // Sistem ayarindan donunce okunan durumlar (pil kisiti, canli guncelleme, bildirim izni) bununla tazelenir.
    var resumeTick by remember { mutableIntStateOf(0) }
    val ekranLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok -> if (ok) vm.kolay.setEkranGonder(true) }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val obs = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_RESUME) { vm.refreshShare(); overlayOk = android.provider.Settings.canDrawOverlays(ctx); resumeTick++ }
        }
        owner.lifecycle.addObserver(obs)
        onDispose { owner.lifecycle.removeObserver(obs) }
    }
    fun toggleShare(key: ShareKey, on: Boolean) {
        deniedKey = null
        if (!on) { vm.setShare(key, false); return }
        if (key == ShareKey.DOSYALAR) {
            // Android 11+: "Tum dosyalara erisim" sistem ayarina yonlendirilir; eskide depolama izni.
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                vm.setShare(key, true)
                if (!grants.dosyalar) ctx.startActivity(com.nabiz.android.dosya.FileService.accessIntent(ctx).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            }
        }
        if (key == ShareKey.KILIT) {
            // Cihaz yoneticisi etkinlestirme ekrani (yalniz force-lock); anahtar hemen acilir, yonetici verilince calisir.
            vm.setShare(key, true)
            if (!grants.kilit) ctx.startActivity(com.nabiz.android.phone.TelKontrol.adminIntent(ctx))
            return
        }
        if (key == ShareKey.BILDIRIMLER) {
            vm.setShare(key, true)
            if (!grants.bildirimErisimi) BackgroundAccess.openNotificationListenerSettings(ctx)
            return
        }
        val perms = runtimePermissions(key)
        if (perms.all { ContextCompat.checkSelfPermission(ctx, it) == PackageManager.PERMISSION_GRANTED }) vm.setShare(key, true)
        else { pendingKey = key; permLauncher.launch(perms) }
    }
    fun openOverlay() = ctx.startActivity(
        android.content.Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION, android.net.Uri.parse("package:" + ctx.packageName))
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
    )

    // Fotograf yedekleme diyaloglari
    var backupAsk by remember { mutableStateOf(false) }
    var albumDialog by remember { mutableStateOf(false) }
    val mediaPerms = com.nabiz.android.aktar.MediaRules.permissions(android.os.Build.VERSION.SDK_INT).toTypedArray()
    val backupPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { _ ->
        if (com.nabiz.android.aktar.MediaRepo.granted(ctx)) backupAsk = true
    }
    // Uyari ayari degisince ana sayfadaki ozet yeniden sayilir (AlertStore akis vermez).
    var alertsTick by remember { mutableIntStateOf(0) }

    var page by rememberSaveable { mutableStateOf<SettingsPage?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    val focus = remember { mutableStateOf<String?>(null) }
    val mainScroll = rememberScrollState()

    val pageContent: @Composable (SettingsPage) -> Unit = { p ->
        when (p) {
            SettingsPage.AKTAR -> AktarPage(vm, overlayOk, ::openOverlay)
            SettingsPage.PAYLAS -> PaylasPage(share, grants, deniedKey, ::toggleShare, onSessiz = {
                try { ctx.startActivity(com.nabiz.android.phone.TelKontrol.policyAccessIntent()) } catch (_: Exception) { }
            }, onAppDetails = { BackgroundAccess.openAppDetails(ctx) })
            SettingsPage.YEDEK -> YedekPage(vm, onEnable = {
                if (com.nabiz.android.aktar.MediaRepo.granted(ctx)) backupAsk = true else backupPermLauncher.launch(mediaPerms)
            }, onAlbums = { albumDialog = true })
            SettingsPage.UYARI -> UyariPage(vm) { alertsTick++ }
            else -> {}
        }
    }

    CompositionLocalProvider(LocalSettingFocus provides focus) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val wide = maxWidth >= WIDE
            val main: @Composable (SettingsPage?) -> Unit = { selected ->
                MainPage(
                    vm, pinnedName, link, share, grants, overlayOk, resumeTick, alertsTick, mainScroll, selected,
                    query, { query = it },
                    onQr = onQr,
                    onOpen = { page = it },
                    onPick = { e ->
                        query = ""
                        if (e.page.sub) page = e.page
                        focus.value = if (e.id == SettingsSearch.pageId(e.page) && e.page.sub) null else e.id
                    },
                    onClose = onBack, onUnpairAsk = { confirm = true },
                    onEkran = { on ->
                        if (!on) vm.kolay.setEkranGonder(false)
                        else {
                            val perm = if (android.os.Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE
                            if (ContextCompat.checkSelfPermission(ctx, perm) == PackageManager.PERMISSION_GRANTED) vm.kolay.setEkranGonder(true) else ekranLauncher.launch(perm)
                        }
                    },
                    onMedyaGrant = { toggleShare(ShareKey.BILDIRIMLER, true) },
                )
            }
            if (wide) {
                val detail = page ?: SettingsPage.AKTAR
                Row(Modifier.fillMaxSize()) {
                    Box(Modifier.width(400.dp).fillMaxHeight()) { main(detail) }
                    Box(Modifier.width(1.dp).fillMaxHeight().background(MaterialTheme.nabiz.separator))
                    Box(Modifier.weight(1f).fillMaxHeight()) {
                        AnimatedContent(detail, transitionSpec = { fadeIn(Motion.spring()) togetherWith fadeOut(Motion.spring()) }, label = "detail") { p ->
                            SubPage(p, onBack = null) { pageContent(p) }
                        }
                    }
                }
            } else {
                // Geri tusu once alt sayfadan ana sayfaya; ana sayfada NabizRoot Ayarlar'i kapatir.
                BackHandler(enabled = page != null) { page = null }
                val reduced = reduceMotion()
                AnimatedContent(
                    targetState = page,
                    transitionSpec = {
                        if (reduced) return@AnimatedContent (fadeIn(com.nabiz.android.ui.theme.NabizMotion.reduced()) togetherWith fadeOut(com.nabiz.android.ui.theme.NabizMotion.reduced()))
                        val push = targetState != null
                        val sp = Motion.spring<IntOffset>()
                        if (push) {
                            (slideInHorizontally(sp) { it } togetherWith (slideOutHorizontally(sp) { -it / 3 } + fadeOut(Motion.spring())))
                        } else {
                            ((slideInHorizontally(sp) { -it / 3 } + fadeIn(Motion.spring())) togetherWith slideOutHorizontally(sp) { it })
                        }.using(SizeTransform(clip = false)).apply { targetContentZIndex = if (push) 1f else 0f }
                    },
                    label = "settingsPage",
                ) { p ->
                    Box(Modifier.fillMaxSize().background(MaterialTheme.nabiz.bg)) {
                        if (p == null) main(null) else SubPage(p, onBack = { page = null }) { pageContent(p) }
                    }
                }
            }
        }
    }

    if (albumDialog) {
        val albumsAll by vm.backup.albumsAll.collectAsStateWithLifecycle()
        val albumSel by vm.backup.albums.collectAsStateWithLifecycle()
        var device by remember { mutableStateOf<List<String>?>(null) }
        LaunchedEffect(Unit) { device = vm.backupAlbums() }
        AlertDialog(
            onDismissRequest = { albumDialog = false },
            title = { Text(t("Albümler")) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    SwitchRow(t("Tümü"), t("Cihazdaki bütün albümler"), albumsAll) { vm.setBackupAlbums(it, albumSel) }
                    if (!albumsAll) (BackupRules.albumChoices(device ?: emptyList(), albumSel)).forEach { a ->
                        SwitchRow(BackupRules.albumLabel(a), "", a in albumSel) { on -> vm.setBackupAlbums(false, if (on) albumSel + a else albumSel - a) }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { albumDialog = false }) { Text(t("Tamam")) } },
        )
    }
    if (backupAsk) AlertDialog(
        onDismissRequest = { backupAsk = false },
        title = { Text(t("Nereden başlansın?")) },
        text = { Text(t("Telefondaki tüm fotoğraflar yedeklenebilir ya da yalnız bundan sonra çekilenler.")) },
        confirmButton = { TextButton(onClick = { backupAsk = false; vm.backupEnable(true) }) { Text(t("Tümünü yedekle")) } },
        dismissButton = { TextButton(onClick = { backupAsk = false; vm.backupEnable(false) }) { Text(t("Bugünden itibaren")) } },
    )
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(t("Eşleşmeyi unut?")) },
            text = { Text(t("Mac'te de eşleşmeyi silmen gerekir; sonra yeniden eşleştirirsin.")) },
            confirmButton = { TextButton(onClick = { confirm = false; onUnpair() }) { Text(t("Unut")) } },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(t("Vazgeç")) } },
        )
    }
}

// ---------------------------------------------------------------- Ana sayfa

@Composable
private fun MainPage(
    vm: MainViewModel, pinnedName: String?, link: LinkState,
    share: com.nabiz.android.phone.ShareFlags, grants: com.nabiz.android.phone.SystemGrants,
    overlayOk: Boolean, resumeTick: Int, alertsTick: Int, scroll: ScrollState, selected: SettingsPage?,
    query: String, onQuery: (String) -> Unit,
    onQr: () -> Unit,
    onOpen: (SettingsPage) -> Unit, onPick: (SettingEntry) -> Unit,
    onClose: () -> Unit, onUnpairAsk: () -> Unit, onEkran: (Boolean) -> Unit, onMedyaGrant: () -> Unit,
) {
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    Column(
        Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(t("Ayarlar"), style = NabizType.display, color = c.text, modifier = Modifier.weight(1f).semantics { heading() })
            Text(
                t("Kapat"), style = NabizType.rowTitle, color = c.accent,
                modifier = Modifier.heightIn(min = 48.dp).pressable { onClose() }.semantics { role = Role.Button }.wrapContentHeight().padding(horizontal = Space.md),
            )
        }
        SearchField(query, onQuery)
        val results = remember(query) { SettingsSearch.filter(SettingsSearch.gorunur, query) }
        if (query.isNotBlank()) {
            SectionLabel(if (results.isEmpty()) t("Sonuç yok") else t("%1\$s sonuç", results.size))
            if (results.isNotEmpty()) Group {
                results.forEachIndexed { i, e ->
                    if (i > 0) RowDivider()
                    NavRow(e.title, if (e.id == SettingsSearch.pageId(e.page)) e.sub else e.page.title + " · " + e.sub) { onPick(e) }
                }
            }
            return@Column
        }

        // Baglanti
        PageHeader(SettingsPage.BAGLANTI)
        val uzakOn by vm.uzakEnabled.collectAsStateWithLifecycle()
        val batteryOk = remember(resumeTick) { BackgroundAccess.batteryUnrestricted(ctx) }
        Group {
            NavRow("qr_esles", sub = if (pinnedName != null) t("Mevcut Mac'in yerini alır") else null) { onQr() }
            RowDivider()
            NavRow("eslesme", sub = pinnedName?.let { t("Eşleşik Mac: %1\$s", it) } ?: t("Eşleşik Mac yok"), enabled = pinnedName != null) { onUnpairAsk() }
            RowDivider()
            SwitchRow("uzak", checked = uzakOn) { vm.setUzakEnabled(it) }
            RowDivider()
            RemoteAddress(vm, link)
            RowDivider()
            StatusRow("pil", granted = batteryOk) { BackgroundAccess.requestBattery(ctx) }
            RowDivider()
            NavRow("autostart") { BackgroundAccess.openAutostart(ctx) }
        }

        // Aktar
        PageHeader(SettingsPage.AKTAR)
        val aktarOn by vm.aktarEnabled.collectAsStateWithLifecycle()
        val aktarAuto by vm.aktarAuto.collectAsStateWithLifecycle()
        val lsOn by vm.lsEnabled.collectAsStateWithLifecycle()
        val lsStrict by vm.lsStrict.collectAsStateWithLifecycle()
        val lsAuto by vm.lsAutoStrangers.collectAsStateWithLifecycle()
        val baloncukOn by vm.baloncukAyar.collectAsStateWithLifecycle()
        val aktarCount = listOf(aktarOn, aktarAuto, lsOn, lsStrict, lsAuto, baloncukOn).count { it }
        val aktarGrant = baloncukOn && !overlayOk
        SummaryGroup(SettingsPage.AKTAR, SettingsSearch.onSummary(aktarCount) + if (aktarGrant) t(" · İzin gerekli") else "", aktarGrant, selected, onOpen)

        // Mac ile paylas
        PageHeader(SettingsPage.PAYLAS)
        val shareOn = listOf(share.bildirimler, share.cagriYonetimi, share.kisiler, share.aramaGecmisi, share.dosyalar, share.sms, share.konum, share.kilit)
        val shareGrant = shareNeeds(share, grants).any { it }
        SummaryGroup(SettingsPage.PAYLAS, SettingsSearch.onSummary(shareOn.count { it }) + if (shareGrant) t(" · İzin gerekli") else "", shareGrant, selected, onOpen)

        // Gunluk kolayliklar
        PageHeader(SettingsPage.KOLAY)
        KolayGroup(vm, share, grants, onEkran, onMedyaGrant)

        // Fotograf yedekleme
        if (com.nabiz.android.Surum.topluYedekVar) {
            PageHeader(SettingsPage.YEDEK)
            val backupOn by vm.backup.enabled.collectAsStateWithLifecycle()
            val albumsAll by vm.backup.albumsAll.collectAsStateWithLifecycle()
            val albumSel by vm.backup.albums.collectAsStateWithLifecycle()
            SummaryGroup(
                SettingsPage.YEDEK,
                if (backupOn) t("Açık · ") + (if (albumsAll) t("Tüm albümler") else BackupRules.albumSummary(albumSel)) else t("Kapalı"),
                false, selected, onOpen,
            )
        }

        // Uyarilar
        PageHeader(SettingsPage.UYARI)
        val alertCount = remember(alertsTick) {
            Subject.entries.sumOf { s -> AlertRule.entries.count { s in it.subjects && vm.alerts.config(it, s).on } }
        }
        SummaryGroup(SettingsPage.UYARI, SettingsSearch.onSummary(alertCount), false, selected, onOpen)

        // Gorunum
        PageHeader(SettingsPage.GORUNUM)
        val style by vm.notifStyle.collectAsStateWithLifecycle()
        val liveOff = remember(resumeTick) { BackgroundAccess.livePromotionOff(ctx) }
        val notifOk = remember(resumeTick) { NotificationManagerCompat.from(ctx).areNotificationsEnabled() }
        Group {
            StatusRow("g_izin", granted = notifOk) { BackgroundAccess.openNotificationSettings(ctx) }
            RowDivider()
            StatusRow("g_canli", granted = !liveOff) { BackgroundAccess.openLiveUpdateSettings(ctx) }
        }
        Box(Modifier.anchor("g_dil")) {
            Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                SectionLabel(SettingsSearch.entry("g_dil").title)
                val secimler = listOf(com.nabiz.android.dil.DilAyari.SISTEM, "tr", "en")
                var dilSecim by remember { mutableStateOf(com.nabiz.android.dil.DilAyari.secim(ctx)) }
                Segmented(listOf(t("Sistem"), "Türkçe", "English"), secimler.indexOf(dilSecim).coerceAtLeast(0), { i ->
                    dilSecim = secimler[i]
                    com.nabiz.android.dil.DilAyari.sec(ctx, secimler[i])
                })
            }
        }
        Box(Modifier.anchor("g_tasarim")) {
            Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                SectionLabel(SettingsSearch.entry("g_tasarim").title)
                NotifStylePicker(style, vm::setNotifStyle)
            }
        }

        // Hakkinda
        PageHeader(SettingsPage.HAKKINDA)
        val version = remember { runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName }.getOrNull() ?: "--" }
        Group {
            InfoRow("h_surum", sub = version + t(" · Sürüm: ") + com.nabiz.android.Surum.etiket)
            RowDivider()
            InfoRow("h_gizlilik", sub = t("Veriler yalnız eşleşmiş Mac'e uçtan uca şifreli gider; Mac diske yazmaz, bulut odası içeriği göremez."))
        }
        Spacer(Modifier.height(Space.xl))
    }
}

/** Arama kutusu: ayar adi ve aciklamasinda suzer. */
@Composable
private fun SearchField(query: String, onQuery: (String) -> Unit) {
    val c = MaterialTheme.nabiz
    OutlinedTextField(
        value = query, onValueChange = onQuery,
        placeholder = { Text(t("Ayarlarda ara"), style = NabizType.body, color = c.textTertiary) },
        singleLine = true, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
        shape = NabizShapes.control, textStyle = NabizType.body.copy(color = c.text),
        trailingIcon = if (query.isEmpty()) null else ({
            Text(
                t("Temizle"), style = NabizType.control, color = c.accent,
                modifier = Modifier.heightIn(min = 48.dp).pressable { onQuery("") }.semantics { role = Role.Button }.wrapContentHeight().padding(horizontal = Space.md),
            )
        }),
        colors = androidx.compose.material3.OutlinedTextFieldDefaults.colors(
            focusedBorderColor = c.accent, unfocusedBorderColor = c.separator, cursorColor = c.accent,
        ),
    )
}

/** Grup basligi + tek satirlik aciklama. Aramadan gruba gidilince capa burasi. */
@Composable
private fun PageHeader(p: SettingsPage) {
    Column(Modifier.fillMaxWidth().anchor(SettingsSearch.pageId(p)).semantics(mergeDescendants = true) { heading() }) {
        SectionLabel(p.title)
        Text(p.desc, style = NabizType.caption, color = MaterialTheme.nabiz.textTertiary, modifier = Modifier.padding(start = Space.lg, top = 2.dp))
    }
}

/** Alt sayfaya giden ozet satiri; iki bolmeli duzende secili olan vurgulanir. */
@Composable
private fun SummaryGroup(p: SettingsPage, summary: String, warn: Boolean, selected: SettingsPage?, onOpen: (SettingsPage) -> Unit) {
    val on = selected == p
    val bg by animateColorAsState(if (on) MaterialTheme.nabiz.accentSoft else Color.Transparent, Motion.spring(), label = "sel")
    Group {
        Box(Modifier.background(bg).semantics { this.selected = on }) {
            NavRow(p.title, summary, warn = warn) { onOpen(p) }
        }
    }
}

/** Uzak adres (Tailscale): alan + kaydet / dene. */
@Composable
private fun RemoteAddress(vm: MainViewModel, link: LinkState) {
    val c = MaterialTheme.nabiz
    var remote by rememberSaveable { mutableStateOf(vm.remoteAddress()) }
    var saved by remember { mutableStateOf(false) }
    var probe by remember { mutableStateOf<String?>(null) }
    val e = SettingsSearch.entry("adres")
    Column(
        Modifier.fillMaxWidth().anchor("adres").animateContentSize(Motion.spring()).padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Text(e.title, style = NabizType.rowTitle, color = c.text)
        Text(t("Mac'in Tailscale adresi (ör. 100.x.x.x ya da mac-adi). İki cihazda da Tailscale kurulu olmalı."), style = NabizType.caption, color = c.textSecondary)
        OutlinedTextField(
            value = remote, onValueChange = { remote = it; saved = false; probe = null },
            label = { Text(t("Uzak adres")) }, singleLine = true, modifier = Modifier.fillMaxWidth(),
            shape = NabizShapes.control, textStyle = NabizType.body.copy(color = c.text),
            colors = androidx.compose.material3.OutlinedTextFieldDefaults.colors(
                focusedBorderColor = c.accent, unfocusedBorderColor = c.separator, focusedLabelColor = c.accent,
                unfocusedLabelColor = c.textSecondary, cursorColor = c.accent,
            ),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(Space.sm), verticalAlignment = Alignment.CenterVertically) {
            PrimaryButton(t("Kaydet"), Modifier.weight(1f)) { vm.saveRemoteAddress(remote); saved = true }
            SecondaryButton(t("Dene"), Modifier.weight(1f)) { probe = t("Deneniyor…"); vm.testRemote(remote) { ok -> probe = if (ok) t("Bağlandı") else t("Ulaşılamadı") } }
        }
        val note = probe ?: if (saved) t("Kaydedildi") else null
        AnimatedVisibility(note != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
            Text(note ?: "", style = NabizType.caption, color = c.textSecondary)
        }
        if (link.phase == LinkPhase.READY) Text(t("Bağlantı yolu: ") + viaLabel(link.via), style = NabizType.caption, color = c.textTertiary)
    }
}

@Composable
private fun KolayGroup(
    vm: MainViewModel, share: com.nabiz.android.phone.ShareFlags, grants: com.nabiz.android.phone.SystemGrants,
    onEkran: (Boolean) -> Unit, onMedyaGrant: () -> Unit,
) {
    val ctx = LocalContext.current
    val kp by vm.kolay.pano.collectAsStateWithLifecycle()
    val kl by vm.kolay.linkAc.collectAsStateWithLifecycle()
    val ke by vm.kolay.ekranGonder.collectAsStateWithLifecycle()
    val ks by vm.kolay.ekranSormadan.collectAsStateWithLifecycle()
    val kb by vm.kolay.bul.collectAsStateWithLifecycle()
    val km by vm.kolay.medya.collectAsStateWithLifecycle()
    val kt by vm.kolay.medyaTus.collectAsStateWithLifecycle()
    Group {
        SwitchRow("k_pano", sub = t("Kopyaladığın Mac ile ortak. Uygulama kapalıyken Hızlı Ayarlar kutucuğu ya da bildirimdeki Pano ile gönder; hassas pano gitmez."), checked = kp) { vm.kolay.setPano(it) }
        RowDivider()
        SwitchRow("k_link", checked = kl) { vm.kolay.setLinkAc(it) }
        RowDivider()
        if (com.nabiz.android.Surum.medyaIzniVar) {
            SwitchRow("k_ekran", sub = t("Yeni ekran görüntüsü kendiliğinden gider; fotoğraf izni gerekir"), checked = ke, onChange = onEkran)
            RowDivider()
        }
        SwitchRow("k_ekran_sor", checked = ks) { vm.kolay.setEkranSormadan(it) }
        RowDivider()
        SwitchRow("k_bul", checked = kb) { vm.kolay.setBul(it) }
        RowDivider()
        SwitchRow("k_medya", sub = t("Çalanı Mac'te gör ve kumanda et; bildirim paylaşımı gerekir"), checked = km,
            needsGrant = km && !(share.bildirimler && grants.bildirimErisimi), onGrant = onMedyaGrant) { vm.kolay.setMedya(it) }
        RowDivider()
        SwitchRow("k_medya_tus", sub = t("Yalnız Mac çalarken ses, oynat, ileri ve geri tuşları Mac'i yönetir"), checked = kt) { vm.kolay.setMedyaTus(it) }
        RowDivider()
        NavRow("k_smartlock", sub = t("Mac yakındayken kilit açık kalsın: Güvenlik ayarlarında Smart Lock'u kur")) {
            try { ctx.startActivity(com.nabiz.android.phone.TelKontrol.smartLockIntent()) }
            catch (_: Exception) { try { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_SETTINGS)) } catch (_: Exception) { } }
        }
    }
}

// ---------------------------------------------------------------- Alt sayfalar

/** Alt sayfa iskeleti: geri ("‹ Ayarlar", yalniz tek bolmede), baslik, tek satirlik aciklama, icerik. */
@Composable
private fun SubPage(p: SettingsPage, onBack: (() -> Unit)?, content: @Composable () -> Unit) {
    val c = MaterialTheme.nabiz
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        if (onBack != null) {
            Text(
                t("‹ Ayarlar"), style = NabizType.rowTitle, color = c.accent,
                modifier = Modifier.heightIn(min = 48.dp).pressable { onBack() }
                    .semantics { role = Role.Button; contentDescription = t("Geri, Ayarlar") }.wrapContentHeight(),
            )
        }
        Column(Modifier.semantics(mergeDescendants = true) { heading() }) {
            Text(p.title, style = NabizType.title, color = c.text)
            Text(p.desc, style = NabizType.caption, color = c.textSecondary, modifier = Modifier.padding(top = 2.dp))
        }
        content()
        Spacer(Modifier.height(Space.xl))
    }
}

@Composable
private fun AktarPage(vm: MainViewModel, overlayOk: Boolean, openOverlay: () -> Unit) {
    val c = MaterialTheme.nabiz
    val aktarOn by vm.aktarEnabled.collectAsStateWithLifecycle()
    val aktarAuto by vm.aktarAuto.collectAsStateWithLifecycle()
    val lsOn by vm.lsEnabled.collectAsStateWithLifecycle()
    val lsStrict by vm.lsStrict.collectAsStateWithLifecycle()
    val lsWarning by vm.lsWarning.collectAsStateWithLifecycle()
    val lsAuto by vm.lsAutoStrangers.collectAsStateWithLifecycle()
    val baloncukOn by vm.baloncukAyar.collectAsStateWithLifecycle()
    SectionLabel("Mac")
    Group {
        SwitchRow("aktar_ac", checked = aktarOn) { vm.setAktarEnabled(it) }
        RowDivider()
        SwitchRow("aktar_oto", sub = t("Sormadan alınır: fotoğraflar Pictures, videolar Movies, diğerleri Download altında Nabız klasörüne"), checked = aktarAuto) { vm.setAktarAuto(it) }
        if (com.nabiz.android.Surum.baloncukVar) {
            RowDivider()
            SwitchRow("baloncuk", sub = t("Gelen istek ekranın üstünde kart olarak çıkar; izin yoksa bildirim gelir"), checked = baloncukOn,
                needsGrant = baloncukOn && !overlayOk, onGrant = openOverlay) { on ->
                vm.setBaloncuk(on)
                // "Diger uygulamalarin uzerinde goster" izni yoksa sistem ayarina yonlendirilir.
                if (on && !overlayOk) openOverlay()
            }
        }
    }
    SectionLabel("LocalSend")
    Group {
        SwitchRow("ls", sub = t("Aynı ağdaki LocalSend cihazları. Tanımadıkların onay ister; \"şifresiz\" cihazlara veri açık gider"), checked = lsOn) { vm.setLsEnabled(it) }
        RowDivider()
        SwitchRow("ls_strict", checked = lsStrict) { vm.setLsStrict(it) }
        RowDivider()
        SwitchRow("ls_auto", checked = lsAuto) { vm.setLsAutoStrangers(it) }
    }
    AnimatedVisibility(lsWarning != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
        Text(lsWarning ?: "", style = NabizType.caption, color = c.warn, modifier = Modifier.padding(horizontal = Space.lg))
    }
    // Telefonun bulut odasinda izin verilen tarayicilar (oda kapaliyken liste bos).
    val bulut by vm.bulutOda.collectAsStateWithLifecycle()
    val tarayicilar = bulut.istemciler.filter { it.izin != com.nabiz.android.bulut.BulutOdaIzin.BEKLIYOR }
    Box(Modifier.anchor("tarayici")) { SectionLabel(SettingsSearch.entry("tarayici").title) }
    Group {
        if (tarayicilar.isEmpty()) {
            InfoRow(t("İzinli tarayıcı yok"), t("Aktar sekmesinde \"Tarayıcıdan bağlan\" ile bağlananlar burada görünür"))
        } else {
            tarayicilar.forEachIndexed { i, t ->
                if (i > 0) RowDivider()
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = Space.lg, vertical = Space.sm),
                    horizontalArrangement = Arrangement.spacedBy(Space.md), verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(t.ad, style = NabizType.rowTitle, color = c.text, maxLines = 2)
                        Text(
                            if (t.izin == com.nabiz.android.bulut.BulutOdaIzin.REDDEDILDI) t("Reddedildi") else if (t.bagli) t("İzinli · bağlı") else t("İzinli · bağlı değil"),
                            style = NabizType.caption, color = c.textSecondary,
                        )
                    }
                    PillAction(t("Unut"), Modifier.semantics { contentDescription = t("%1\$s unut", t.ad) }) { vm.bulutUnut(t.cid) }
                }
            }
            RowDivider()
            NavRow(t("Tümünü unut"), t("Bağlılar kapanır; yeniden gelirse izin sorulur")) { vm.bulutUnutHepsi() }
        }
    }
}

/** Paylasim anahtarlarinin "acik ama sistem izni yok" durumu (ozet ve satirlar ayni kaynaktan). */
private fun shareNeeds(share: com.nabiz.android.phone.ShareFlags, g: com.nabiz.android.phone.SystemGrants) = listOf(
    share.bildirimler && !g.bildirimErisimi, share.cagriYonetimi && !g.cagri, share.kisiler && !g.kisiler,
    share.aramaGecmisi && !g.aramaGecmisi, share.dosyalar && !g.dosyalar, share.sms && !g.sms,
    share.konum && !g.konum, share.kilit && !g.kilit,
)

@Composable
private fun PaylasPage(
    share: com.nabiz.android.phone.ShareFlags, grants: com.nabiz.android.phone.SystemGrants, deniedKey: ShareKey?,
    toggle: (ShareKey, Boolean) -> Unit, onSessiz: () -> Unit, onAppDetails: () -> Unit,
) {
    val c = MaterialTheme.nabiz
    val need = shareNeeds(share, grants)
    val rows = listOf(
        Triple("p_bildirim", ShareKey.BILDIRIMLER, share.bildirimler),
        Triple("p_cagri", ShareKey.CAGRI, share.cagriYonetimi),
        Triple("p_kisi", ShareKey.KISILER, share.kisiler),
        Triple("p_gecmis", ShareKey.ARAMA_GECMISI, share.aramaGecmisi),
        Triple("p_dosya", ShareKey.DOSYALAR, share.dosyalar),
        Triple("p_sms", ShareKey.SMS, share.sms),
        Triple("p_konum", ShareKey.KONUM, share.konum),
        Triple("p_kilit", ShareKey.KILIT, share.kilit),
    )
    val subs = mapOf(
        "p_cagri" to if (com.nabiz.android.Surum.aramaGecmisiVar) t("Mac'ten yanıtla, reddet, ara. Gelen numara için arama kaydı izni de istenir") else t("Mac'ten yanıtla, reddet, ara"),
        "p_dosya" to t("Mac'ten telefondaki dosyalara göz at ve indir"),
        "p_kilit" to t("Yalnız ekranı kapatıp kilitler; cihaz yöneticisi izni gerekir"),
    )
    Group {
        rows.forEachIndexed { i, (id, key, on) ->
            val surumdeVar = when (key) {
                ShareKey.SMS -> com.nabiz.android.Surum.smsVar
                ShareKey.DOSYALAR -> com.nabiz.android.Surum.dosyalarVar
                ShareKey.ARAMA_GECMISI -> com.nabiz.android.Surum.aramaGecmisiVar
                else -> true
            }
            if (!surumdeVar) return@forEachIndexed
            if (i > 0) RowDivider()
            SwitchRow(id, sub = subs[id], checked = on, needsGrant = need[i], onGrant = { toggle(key, true) }) { toggle(key, it) }
        }
        RowDivider()
        StatusRow("p_sessiz", sub = t("Rahatsız Etmeyin erişimi; titreşim ve sesli için gerekmez"), granted = grants.rahatsizEtme, onClick = onSessiz)
    }
    AnimatedVisibility(deniedKey != null, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
        Text(
            t("İzin verilmedi. Uygulama ayarlarından ver."), style = NabizType.caption, color = c.warn,
            modifier = Modifier.heightIn(min = 48.dp).pressable { onAppDetails() }.semantics { role = Role.Button }
                .wrapContentHeight().padding(horizontal = Space.lg),
        )
    }
    Text(t("Veriler yalnız eşleşmiş Mac'e şifreli gider; Mac diske yazmaz."), style = NabizType.caption, color = c.textTertiary, modifier = Modifier.padding(horizontal = Space.lg))
}

@Composable
private fun YedekPage(vm: MainViewModel, onEnable: () -> Unit, onAlbums: () -> Unit) {
    val backupOn by vm.backup.enabled.collectAsStateWithLifecycle()
    val backupCharging by vm.backup.onlyCharging.collectAsStateWithLifecycle()
    val backupVideos by vm.backup.videos.collectAsStateWithLifecycle()
    val albumsAll by vm.backup.albumsAll.collectAsStateWithLifecycle()
    val albumSel by vm.backup.albums.collectAsStateWithLifecycle()
    Group {
        SwitchRow("y_ac", checked = backupOn) { on -> if (!on) vm.backupDisable() else onEnable() }
        RowDivider()
        SwitchRow("y_sarj", checked = backupCharging) { vm.setBackupCharging(it) }
        RowDivider()
        SwitchRow("y_video", checked = backupVideos) { vm.setBackupVideos(it) }
        RowDivider()
        NavRow("y_album", sub = if (albumsAll) t("Tümü") else BackupRules.albumSummary(albumSel)) { onAlbums() }
    }
}

@Composable
private fun UyariPage(vm: MainViewModel, onChanged: () -> Unit) {
    AlertGroup(t("Telefon"), Subject.TELEFON, vm.alerts, onChanged)
    AlertGroup("Mac", Subject.MAC, vm.alerts, onChanged)
    Group { NavRow("u_test") { vm.testAlert() } }
}

// ---------------------------------------------------------------- Satirlar

@Composable
private fun Group(content: @Composable () -> Unit) {
    // Inset grouped: cam grup, satirlar arasi inset ayirici; icerik buyuyunce yumusak.
    GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
        Column(Modifier.fillMaxWidth().animateContentSize(Motion.spring())) { content() }
    }
}

/** iOS inset ayirici: sol inset ile ince cizgi. */
@Composable
private fun RowDivider() {
    Box(Modifier.fillMaxWidth().padding(start = Space.lg).height(1.dp).background(MaterialTheme.nabiz.separator))
}

/** Capa: aramadan gelince gorunur alana kaydirir ve kisa sure vurgular. */
@Composable
private fun Modifier.anchor(id: String?): Modifier {
    if (id == null) return this
    val focus = LocalSettingFocus.current
    val req = remember { BringIntoViewRequester() }
    val hit = focus.value == id
    LaunchedEffect(hit) {
        if (hit) {
            delay(380) // alt sayfa gecisi bitsin
            req.bringIntoView()
            delay(1600)
            if (focus.value == id) focus.value = null
        }
    }
    val bg by animateColorAsState(if (hit) MaterialTheme.nabiz.accentSoft else Color.Transparent, Motion.spring(), label = "hit")
    return this.bringIntoViewRequester(req).background(bg)
}

/** `key` arama dizinindeki id ise baslik/aciklama oradan gelir; degilse metnin kendisidir. */
private fun known(key: String): SettingEntry? = SettingsSearch.all.firstOrNull { it.id == key }

/** Gezinme satiri: baslik, aciklama, ok. Tek odak, rol Button. */
@Composable
private fun NavRow(key: String, sub: String? = null, enabled: Boolean = true, warn: Boolean = false, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    val e = known(key)
    val title = e?.title ?: key
    val s = sub ?: e?.sub ?: ""
    Row(
        Modifier.fillMaxWidth().anchor(e?.id).heightIn(min = 52.dp).pressable(0.98f, enabled, onClick)
            .semantics(mergeDescendants = true) { role = Role.Button }
            .padding(horizontal = Space.lg, vertical = Space.md),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = NabizType.rowTitle, color = if (enabled) c.text else c.textTertiary)
            if (s.isNotEmpty()) Text(s, style = NabizType.caption, color = if (warn) c.warn else c.textSecondary)
        }
        Text("›", style = NabizType.headline, color = c.textTertiary, modifier = Modifier.padding(start = Space.sm).clearAndSetSemantics { })
    }
}

/** Bilgi satiri (dokunulmaz), tek odak. */
@Composable
private fun InfoRow(key: String, sub: String? = null) {
    val c = MaterialTheme.nabiz
    val e = known(key)
    Column(
        Modifier.fillMaxWidth().anchor(e?.id).heightIn(min = 52.dp).semantics(mergeDescendants = true) { }
            .padding(horizontal = Space.lg, vertical = Space.md),
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
    ) {
        Text(e?.title ?: key, style = NabizType.rowTitle, color = c.text)
        Text(sub ?: e?.sub ?: "", style = NabizType.caption, color = c.textSecondary)
    }
}

/** Sistem izni satiri: tek tip durum "Açık" ya da "İzin gerekli · Ver". Dokununca ilgili sistem ayari acilir. */
@Composable
private fun StatusRow(key: String, sub: String? = null, granted: Boolean, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    val e = known(key)
    Row(
        Modifier.fillMaxWidth().anchor(e?.id).heightIn(min = 52.dp).pressable(0.98f, true, onClick)
            .semantics(mergeDescendants = true) { role = Role.Button; stateDescription = if (granted) t("Açık") else t("İzin gerekli") }
            .padding(horizontal = Space.lg, vertical = Space.md),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(e?.title ?: key, style = NabizType.rowTitle, color = c.text)
            Text(sub ?: e?.sub ?: "", style = NabizType.caption, color = c.textSecondary)
            Text(
                if (granted) t("Açık") else t("İzin gerekli · Ver"), style = NabizType.micro,
                color = if (granted) c.accent else c.warn, modifier = Modifier.clearAndSetSemantics { },
            )
        }
        Text("›", style = NabizType.headline, color = c.textTertiary, modifier = Modifier.padding(start = Space.sm).clearAndSetSemantics { })
    }
}

/**
 * Anahtarli ayar satiri: tum satir tek odak ve tek dokunma alani (rol Switch, durum okunur).
 * `needsGrant`: anahtar acik ama sistem izni yok; "İzin gerekli · Ver" gosterilir, Ver ozel eylemle de calisir.
 */
@Composable
private fun SwitchRow(
    key: String, sub: String? = null, checked: Boolean, needsGrant: Boolean = false, onGrant: (() -> Unit)? = null,
    onChange: (Boolean) -> Unit,
) {
    val c = MaterialTheme.nabiz
    val e = known(key)
    val title = e?.title ?: key
    val s = sub ?: e?.sub ?: ""
    Row(
        Modifier.fillMaxWidth().anchor(e?.id).heightIn(min = 52.dp)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .semantics {
                if (needsGrant && onGrant != null) customActions = listOf(CustomAccessibilityAction(t("İzni ver")) { onGrant(); true })
            }
            .padding(horizontal = Space.lg, vertical = Space.sm),
        horizontalArrangement = Arrangement.spacedBy(Space.md), verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = NabizType.rowTitle, color = c.text)
            if (needsGrant) {
                Text(
                    t("İzin gerekli · Ver"), style = NabizType.micro, color = c.warn,
                    // TalkBack'te ayri odak olmasin: "İzni ver" satirin ozel eylemi.
                    modifier = (if (onGrant != null) Modifier.pressable { onGrant() } else Modifier).clearAndSetSemantics { }.padding(vertical = 2.dp),
                )
            } else if (s.isNotEmpty()) Text(s, style = NabizType.caption, color = c.textSecondary)
        }
        NabizSwitch(checked = checked, onCheckedChange = null, modifier = Modifier.clearAndSetSemantics { })
    }
}

@Composable
private fun AlertGroup(title: String, subject: Subject, store: AlertStore, onChanged: () -> Unit) {
    SectionLabel(title)
    Group {
        AlertRule.entries.filter { subject in it.subjects }.forEachIndexed { idx, rule ->
            if (idx > 0) RowDivider()
            var cfg by remember { mutableStateOf(store.config(rule, subject)) }
            AlertRow(rule, subject, cfg) { n: RuleConfig ->
                val toggled = n.on != cfg.on
                cfg = n
                store.setOn(rule, subject, n.on); store.setEsik(rule, subject, n.esik); store.setSureDk(rule, subject, n.sureDk)
                if (toggled) onChanged()
            }
        }
    }
}

@Composable
private fun AlertRow(rule: AlertRule, subject: Subject, cfg: RuleConfig, onChange: (RuleConfig) -> Unit) {
    val c = MaterialTheme.nabiz
    val esik = rule.esikRange(subject)
    val sure = rule.sureRange
    Column(Modifier.fillMaxWidth().anchor(SettingsSearch.alertId(rule, subject))) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 52.dp)
                .toggleable(value = cfg.on, role = Role.Switch) { onChange(cfg.copy(on = it)) }
                .padding(horizontal = Space.lg, vertical = Space.sm),
            horizontalArrangement = Arrangement.spacedBy(Space.md), verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(rule.ad, style = NabizType.rowTitle, color = c.text)
                Text(rule.describe(subject, cfg), style = NabizType.caption, color = c.textSecondary)
            }
            NabizSwitch(checked = cfg.on, onCheckedChange = null, modifier = Modifier.clearAndSetSemantics { })
        }
        AnimatedVisibility(cfg.on && (esik != null || sure != null), enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
            Column(Modifier.fillMaxWidth().padding(start = Space.lg, end = Space.lg, bottom = Space.sm)) {
                if (esik != null) {
                    Slider(
                        value = cfg.esik.toFloat().coerceIn(esik.first.toFloat(), esik.last.toFloat()),
                        onValueChange = { onChange(cfg.copy(esik = it.toInt())) },
                        valueRange = esik.first.toFloat()..esik.last.toFloat(),
                        steps = (esik.last - esik.first - 1).coerceAtLeast(0), colors = nabizSliderColors(),
                        modifier = Modifier.semantics { contentDescription = rule.ad + t(" eşiği") },
                    )
                }
                if (sure != null) {
                    if (rule == AlertRule.CPU_YUKSEK) Text(t("Süre"), style = NabizType.caption, color = c.textTertiary)
                    Slider(
                        value = cfg.sureDk.toFloat().coerceIn(sure.first.toFloat(), sure.last.toFloat()),
                        onValueChange = { onChange(cfg.copy(sureDk = it.toInt())) },
                        valueRange = sure.first.toFloat()..sure.last.toFloat(),
                        steps = (sure.last - sure.first - 1).coerceAtLeast(0), colors = nabizSliderColors(),
                        modifier = Modifier.semantics { contentDescription = rule.ad + t(" süresi") },
                    )
                }
            }
        }
    }
}

/** Anahtarin calismasi icin gerekenler (arama yonetiminde arama kaydi yalniz gelen numara icin istenir). */
private fun requiredPermissions(key: ShareKey): Array<String> =
    if (key == ShareKey.CAGRI) runtimePermissions(key).filter { it != Manifest.permission.READ_CALL_LOG }.toTypedArray() else runtimePermissions(key)

/** Play surumunde manifestte olmayan izinler (READ_CALL_LOG, SMS) listeden atilir; yoksa "hepsi verildi" hic olmaz. */
private fun runtimePermissions(key: ShareKey): Array<String> = com.nabiz.android.Surum.izinler(runtimePermissionsTam(key))

private fun runtimePermissionsTam(key: ShareKey): Array<String> = when (key) {
    ShareKey.CAGRI -> arrayOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.ANSWER_PHONE_CALLS, Manifest.permission.CALL_PHONE, Manifest.permission.READ_CALL_LOG)
    ShareKey.KISILER -> arrayOf(Manifest.permission.READ_CONTACTS)
    ShareKey.ARAMA_GECMISI -> arrayOf(Manifest.permission.READ_CALL_LOG)
    ShareKey.BILDIRIMLER -> emptyArray()
    ShareKey.DOSYALAR -> if (android.os.Build.VERSION.SDK_INT >= 30) emptyArray() else arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    ShareKey.SMS -> arrayOf(Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.RECEIVE_SMS)
    ShareKey.KILIT -> emptyArray()
    // Bolum 23.4: hassas konum (Android 12+ ikisi birlikte istenir); arka plan konumu ISTENMEZ.
    ShareKey.KONUM -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
}
