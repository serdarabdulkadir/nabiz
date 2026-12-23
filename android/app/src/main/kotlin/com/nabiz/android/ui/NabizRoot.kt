package com.nabiz.android.ui

import com.nabiz.android.dil.t
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.IntOffset
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nabiz.android.localsend.LsVisible
import com.nabiz.android.localsend.lsPeer
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkReason
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NabizRoot(requestedTab: Int = -1, onTabHandled: () -> Unit = {}, vm: MainViewModel = viewModel()) {
    val link by vm.link.collectAsStateWithLifecycle()
    val phone by vm.phone.collectAsStateWithLifecycle()
    val backupOn by vm.backup.enabled.collectAsStateWithLifecycle()
    val backupSt by vm.backup.status.collectAsStateWithLifecycle()
    val backupProgress by vm.backup.progress.collectAsStateWithLifecycle()
    val backupSkipped by vm.backup.skipped.collectAsStateWithLifecycle()
    val backupLine = if (backupOn) com.nabiz.android.yedek.BackupRules.statusLine(backupSt.bekleyen, backupSt.son, System.currentTimeMillis() / 1000) else null
    val pinned by vm.pinned.collectAsStateWithLifecycle()
    val found by vm.found.collectAsStateWithLifecycle()
    val ai by vm.ai.collectAsStateWithLifecycle()
    val aiSyncing by vm.aiSyncing.collectAsStateWithLifecycle()
    val transfers by vm.transfers.collectAsStateWithLifecycle()
    val aktarOn by vm.aktarEnabled.collectAsStateWithLifecycle()
    val ctx = LocalContext.current
    val lsDevices by vm.lsDevices.collectAsStateWithLifecycle()
    val lsOn by vm.lsEnabled.collectAsStateWithLifecycle()
    val lsWarning by vm.lsWarning.collectAsStateWithLifecycle()
    // Dosya secici hangi hedef icin acildi: null = Mac, dolu = LocalSend cihazi (parmak izi).
    var pickTarget by remember { mutableStateOf<String?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val t = pickTarget
        pickTarget = null
        if (uris.isNotEmpty()) {
            if (t == null) com.nabiz.android.aktar.AktarService.send(ctx, uris) else com.nabiz.android.aktar.AktarService.sendLs(ctx, uris, t)
        }
    }
    val bulut by vm.bulutOda.collectAsStateWithLifecycle()
    val baloncukOn by vm.baloncukAyar.collectAsStateWithLifecycle()
    val baloncukOge by vm.baloncukOge.collectAsStateWithLifecycle(initialValue = emptyList())
    // Tarayiciya dosya sunmak icin secici: hedef tarayici cid'si.
    var bulutTarget by remember { mutableStateOf<String?>(null) }
    val bulutPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        val t = bulutTarget
        bulutTarget = null
        if (t != null && uris.isNotEmpty()) vm.bulutSun(t, uris)
    }
    var mediaOpen by remember { mutableStateOf(false) }
    var kumandaOpen by rememberSaveable { mutableStateOf(false) }
    var macDosyaOpen by rememberSaveable { mutableStateOf(false) }
    var macEkranOpen by rememberSaveable { mutableStateOf(false) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var settings by rememberSaveable { mutableStateOf(false) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    // Telefon olcumleri ekran gorunurken 2 sn'de bir.
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) { vm.refreshPhone(); delay(2000) }
        }
    }
    LaunchedEffect(requestedTab) {
        if (requestedTab in 0..2) { tab = requestedTab; settings = false; onTabHandled() }
    }
    // AI sekmesi (4.) yalniz son ai.state'te saglayici varken var; yoksa Mac'e donulur.
    LaunchedEffect(ai.isNotEmpty()) { if (ai.isEmpty() && tab == 3) tab = 1 }
    // AI sekmesi gorunurken (ekran acik, bagli) Mac'ten yenileme iste: acilinca ve 60 sn'de bir.
    val aiVisible = tab == 3 && ai.isNotEmpty() && !settings && link.phase == LinkPhase.READY
    LaunchedEffect(aiVisible, lifecycle) {
        if (!aiVisible) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) { vm.aiSync(false); delay(60_000) }
        }
    }
    BackHandler(enabled = settings) { settings = false }
    // Bolum 24.3: ilk acilis ya da pin yokken kurulum; eslesme unutulunca yeniden acilir.
    var kurulum by rememberSaveable { mutableStateOf(if (pinned == null) com.nabiz.android.ui.kurulum.KurulumAdim.HOSGELDIN else null) }
    var oncekiPin by remember { mutableStateOf(pinned != null) }
    LaunchedEffect(pinned != null) {
        if (oncekiPin && pinned == null) kurulum = com.nabiz.android.ui.kurulum.KurulumAdim.HOSGELDIN
        oncekiPin = pinned != null
    }
    val qrAc = { kurulum = com.nabiz.android.ui.kurulum.KurulumAdim.BAGLA }

    Box(Modifier.fillMaxSize().background(MaterialTheme.nabiz.bg).statusBarsPadding().navigationBarsPadding()) {
        AnimatedContent(
            targetState = settings,
            transitionSpec = {
                val push = targetState
                val sp = Motion.spring<IntOffset>()
                if (push) {
                    (slideInHorizontally(sp) { it } togetherWith (slideOutHorizontally(sp) { -it / 3 } + fadeOut(Motion.spring())))
                } else {
                    ((slideInHorizontally(sp) { -it / 3 } + fadeIn(Motion.spring())) togetherWith slideOutHorizontally(sp) { it })
                }.using(SizeTransform(clip = false)).apply { targetContentZIndex = if (push) 1f else 0f }
            },
            label = "settings",
        ) { inSettings ->
            Column(Modifier.fillMaxSize().background(MaterialTheme.nabiz.bg)) {
                if (inSettings) {
                    SettingsScreen(vm, pinnedName = pinned?.name, link = link, onUnpair = vm::unpair, onBack = { settings = false }, onQr = qrAc)
                } else {
                    Column(Modifier.padding(horizontal = Space.lg).padding(top = Space.md), verticalArrangement = Arrangement.spacedBy(Space.md)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text("Nabız", style = NabizType.display, color = MaterialTheme.nabiz.text, modifier = Modifier.semantics { heading() })
                            Text(
                                t("Ayarlar"), style = NabizType.rowTitle, color = MaterialTheme.nabiz.accent,
                                modifier = Modifier.heightIn(min = 48.dp).pressable { settings = true }.semantics { role = Role.Button }
                                    .wrapContentHeight().padding(horizontal = Space.md),
                            )
                        }
                        TeshisSatiri(vm, onQr = qrAc)
                        Segmented(
                            listOf(t("Telefon"), "Mac" + (link.rttMs?.takeIf { link.phase == LinkPhase.READY }?.let { " · $it ms" } ?: ""), t("Aktar")) + (if (ai.isNotEmpty()) listOf("AI") else emptyList()),
                            tab.coerceAtMost(if (ai.isNotEmpty()) 3 else 2), { tab = it },
                        )
                    }
                    PullToRefreshBox(
                        isRefreshing = aiSyncing && tab == 3,
                        onRefresh = { if (tab == 3 && ai.isNotEmpty()) vm.aiSync(true) },
                        modifier = Modifier.fillMaxWidth().weight(1f),
                    ) {
                    Column(
                        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = Space.lg, vertical = Space.md),
                        verticalArrangement = Arrangement.spacedBy(Space.sm),
                    ) {
                        val reduced = reduceMotion()
                        AnimatedContent(
                            targetState = tab,
                            transitionSpec = {
                                if (reduced) return@AnimatedContent (fadeIn(com.nabiz.android.ui.theme.NabizMotion.reduced()) togetherWith fadeOut(com.nabiz.android.ui.theme.NabizMotion.reduced()))
                                val dir = if (targetState > initialState) 1 else -1
                                val sp = Motion.spring<IntOffset>()
                                ((slideInHorizontally(sp) { (it * 0.08f * dir).toInt() } + fadeIn(Motion.spring()))
                                    togetherWith (slideOutHorizontally(sp) { (-it * 0.08f * dir).toInt() } + fadeOut(Motion.spring())))
                                    .using(SizeTransform(clip = false))
                            },
                            label = "tab",
                        ) { t ->
                            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                                if (t == 0) PhoneTab(phone, vm.history, backupLine, backupProgress, backupSkipped) { vm.backupNow() } else if (t == 2) {
                                    AktarTab(
                                        link, aktarOn, transfers, { pickTarget = null; picker.launch(arrayOf("*/*")) }, vm::aktarCancel, vm::aktarAccept, vm::aktarReject,
                                        if (lsOn) LsVisible.filter(lsDevices, link.lsPeer()) else emptyList(), { d -> pickTarget = d.id; picker.launch(arrayOf("*/*")) },
                                        { t -> com.nabiz.android.aktar.AktarOpen.open(ctx, t) },
                                        if (lsOn) lsWarning else null, { mediaOpen = true }, vm::aktarTemizle,
                                        onScan = { ctx.startActivity(com.nabiz.android.tarama.TaramaActivity.intent(ctx, istek = false)) },
                                    )
                                    BulutOdaCard(
                                        bulut, vm::bulutBaslat, vm::bulutDurdur, vm::bulutIzin, vm::bulutUnut,
                                    ) { cid -> bulutTarget = cid; bulutPicker.launch(arrayOf("*/*")) }
                                } else if (t == 3 && ai.isNotEmpty()) AiTab(ai, aiSyncing) else MacTab(link, vm::sendCmd, vm.history, found, pinned?.id, vm::connectTo, vm::rescan, vm::macMedya, onKumanda = { kumandaOpen = true }, onMacDosya = { macDosyaOpen = true }, onMacEkran = { macEkranOpen = true })
                            }
                        }
                        Spacer(Modifier.height(Space.xl))
                    }
                    }
                }
            }
        }
        // Uygulama ekrandayken gelen istek karti uygulama icinde (overlay yalniz uygulama disindayken).
        if (baloncukOn && baloncukOge.isNotEmpty()) BaloncukKatman(baloncukOge, Modifier.align(Alignment.TopCenter))
    }

    if (mediaOpen) Box(Modifier.fillMaxSize().background(MaterialTheme.nabiz.bg).statusBarsPadding().navigationBarsPadding()) {
        MediaPicker(
            onClose = { mediaOpen = false },
            onSend = { uris ->
                mediaOpen = false
                com.nabiz.android.aktar.AktarService.send(ctx, uris)
            },
            macName = link.macName ?: pinned?.name, macReady = link.phase == LinkPhase.READY && aktarOn,
            lsDevices = if (lsOn) LsVisible.filter(lsDevices, link.lsPeer()) else emptyList(),
            onSendLs = { d, uris ->
                mediaOpen = false
                com.nabiz.android.aktar.AktarService.sendLs(ctx, uris, d.id)
            },
        )
    }

    if (macDosyaOpen) com.nabiz.android.ui.mac.MacDosyaScreen(onClose = { macDosyaOpen = false })
    if (macEkranOpen) com.nabiz.android.ui.mac.MacEkranScreen(onClose = { macEkranOpen = false }, onKumanda = { macEkranOpen = false; kumandaOpen = true })
    if (kumandaOpen) com.nabiz.android.ui.kumanda.KumandaScreen(onClose = { kumandaOpen = false })
    kurulum?.let { a -> androidx.compose.runtime.key(a) { com.nabiz.android.ui.kurulum.KurulumScreen(vm, a) { kurulum = null } } }

    if (link.phase == LinkPhase.AWAIT_SAS && link.sas != null) {
        AlertDialog(
            onDismissRequest = {},
            title = { Text(t("Eşleşme kodu")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                    Text(t("Mac'te de aynı kod görünüyorsa onayla."))
                    Text(link.sas!!, style = NabizType.code, color = MaterialTheme.nabiz.text)
                }
            },
            confirmButton = { TextButton(onClick = { vm.confirmSas(true) }) { Text(t("Onayla")) } },
            dismissButton = { TextButton(onClick = { vm.confirmSas(false) }) { Text(t("Reddet")) } },
        )
    }
}

fun reasonText(r: LinkReason, peerVersion: Int? = null): String? = when (r) {
    LinkReason.NONE -> null
    LinkReason.NOT_FOUND -> t("Mac bulunamadı")
    LinkReason.LOST -> t("Bağlantı koptu, yeniden deneniyor")
    LinkReason.REJECTED -> t("Eşleşme reddedildi")
    LinkReason.KEY_CHANGED -> t("Eşleşme anahtarı değişti: Ayarlar'dan eşleşmeyi unutup yeniden eşleştir")
    LinkReason.PROTOCOL -> t("Protokol hatası")
    LinkReason.SLEEPING -> t("Mac uykuda")
    LinkReason.MAC_ESKI -> t("Mac'teki Nabız'ı güncelle ya da QR ile eşleş")
    LinkReason.VERSION -> t("Mac'teki Nabız farklı sürümde (v%1\$s). İki uygulamayı da güncelleyin.", peerVersion ?: "?")
}
