package com.nabiz.android.ui

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.t
import androidx.compose.ui.Alignment

import androidx.compose.foundation.layout.height

import androidx.compose.foundation.layout.fillMaxHeight

import androidx.compose.foundation.layout.IntrinsicSize

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.LinkReason
import com.nabiz.android.peer.LinkState
import com.nabiz.android.peer.LinkVia
import com.nabiz.android.peer.MacService
import com.nabiz.android.peer.MacSource
import com.nabiz.android.service.MacCardModel
import com.nabiz.android.peer.Snapshot
import com.nabiz.android.peer.SensorStats
import com.nabiz.android.stats.HistoryStore
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import androidx.compose.material3.TextButton
import androidx.compose.material3.AlertDialog
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.nabiz.android.yedek.BackupRules
import com.nabiz.android.yedek.SkippedItem
import java.text.DateFormat
import java.util.Date

private val none = Format.NONE

fun viaLabel(v: LinkVia): String = when (v) {
    LinkVia.REMOTE -> t("Uzak (Tailscale)")
    LinkVia.RELAY -> t("Uzak")
    LinkVia.LOCAL -> t("Yerel")
}

@Composable
private fun Pair2(a: @Composable (Modifier) -> Unit, b: @Composable (Modifier) -> Unit) {
    // Ayni satirdaki iki karo her zaman esit boyda.
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
        a(Modifier.weight(1f).fillMaxHeight()); b(Modifier.weight(1f).fillMaxHeight())
    }
}

private fun thermalText(t: String?): String = when (t) {
    "normal" -> "Normal"; "warn" -> t("Isınıyor"); "critical" -> t("Kritik"); else -> none
}

private fun pressureText(p: String?): String? = when (p) {
    "normal" -> t("Baskı normal"); "warn" -> t("Baskı uyarı"); "critical" -> t("Baskı kritik"); else -> null
}

@Composable
fun PhoneTab(
    s: Snapshot?, history: HistoryStore, backupLine: String? = null,
    backupProgress: Pair<Int, Int>? = null, skipped: List<SkippedItem> = emptyList(), onBackupNow: () -> Unit = {},
) {
    val c = MaterialTheme.nabiz
    val bat = s?.battery
    val mem = s?.mem
    val disk = s?.disk
    val memPct = mem?.let { Format.percent(it.used, it.total) }
    val diskPct = disk?.let { Format.percent(it.used, it.total) }
    val batColor = if ((bat?.level ?: 100) <= 20 && bat?.charging != true) c.bad else if (bat?.charging == true) c.good else c.accent
    Pair2(
        { m ->
            RingTile(
                t("Pil"), bat?.level?.let { it / 100f }, bat?.let { Ceviri.yuzde(it.level) } ?: none, batColor, m,
                detail = bat?.let { (if (it.charging) t("Şarj oluyor") else t("Şarjda değil")) + (it.temp?.let { t -> " · " + Format.temp(t) } ?: "") },
                detailIcon = if (bat?.charging == true) com.nabiz.android.R.drawable.ic_bolt else null,
            )
        },
        { m -> RingTile(t("Bellek"), memPct?.let { it / 100f }, memPct?.let { Ceviri.yuzde(it) } ?: none, levelColor(memPct, 75, 90), m, detail = mem?.let { Format.bytes(it.used) + " / " + Format.bytes(it.total) }) },
    )
    Pair2(
        { m -> RingTile(t("Depolama"), diskPct?.let { it / 100f }, diskPct?.let { Ceviri.yuzde(it) } ?: none, levelColor(diskPct, 75, 90), m, detail = disk?.let { Format.bytes(it.used) + " / " + Format.bytes(it.total) }) },
        { m -> NetTile(s?.net?.down, s?.net?.up, m) },
    )
    Pair2(
        { m -> Tile(t("Termal"), thermalText(s?.thermal), m) },
        { m -> Tile(t("Çalışma süresi"), s?.uptime?.let { Format.uptime(it) } ?: none, m) },
    )
    val batH by history.phoneBattery.collectAsState()
    val memH by history.phoneMemory.collectAsState()
    Pair2(
        { m -> SparkTile(t("Pil"), batH, batColor, m) },
        { m -> SparkTile(t("Bellek"), memH, levelColor(memPct, 75, 90), m) },
    )
    // Bolum 19.2: foto yedekleme acikken "Son yedek · 5 dk önce · 12 bekliyor".
    var showSkipped by remember { mutableStateOf(false) }
    androidx.compose.animation.AnimatedVisibility(backupLine != null) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Space.sm), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(backupLine ?: "", style = NabizType.caption, color = c.textSecondary)
                BackupRules.skippedLabel(skipped.size)?.let {
                    Text(it, style = NabizType.caption, color = c.bad, modifier = Modifier.heightIn(min = 48.dp).pressable { showSkipped = true }.wrapContentHeight())
                }
            }
            val running = backupProgress != null
            PillAction(
                if (backupProgress != null) BackupRules.progressLabel(backupProgress.first, backupProgress.second) else t("Şimdi yedekle"),
                enabled = !running,
            ) { onBackupNow() }
        }
    }
    if (showSkipped) AlertDialog(
        onDismissRequest = { showSkipped = false },
        title = { Text(t("Atlanan %1\$s", skipped.size)) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(Space.xs)) { skipped.forEach { Text(t("%1\$s · %2\$s deneme", it.name, it.attempts), style = NabizType.caption) } } },
        confirmButton = { TextButton(onClick = { showSkipped = false }) { Text(t("Tamam")) } },
    )
}

@Composable
fun MacTab(
    link: LinkState, onCmd: (String) -> Unit, history: HistoryStore,
    found: List<MacService> = emptyList(), pinnedId: String? = null, onConnect: (String) -> Unit = {}, onRescan: () -> Unit = {}, onMedya: (String) -> Unit = {},
    onKumanda: () -> Unit = {}, onTara: () -> Unit = {}, onMacDosya: () -> Unit = {}, onMacEkran: () -> Unit = {},
) {
    val c = MaterialTheme.nabiz
    val s = link.macSnap
    if (link.phase != LinkPhase.READY && link.reason == LinkReason.SLEEPING) {
        GlassSurface(Modifier.fillMaxWidth()) { Column(
            Modifier.fillMaxWidth().padding(Space.xl),
            verticalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            Text(MacCardModel.sleepingText(link.lastSeenAt), style = NabizType.headline, color = c.text)
            Text(t("Uyanınca otomatik bağlanır"), style = NabizType.body, color = c.textSecondary)
        } }
        return
    }
    if (link.phase == LinkPhase.READY && s == null) {
        MacSkeleton(link.macName)
        return
    }
    if (link.phase != LinkPhase.READY || s == null) {
        GlassSurface(Modifier.fillMaxWidth()) { Column(
            Modifier.fillMaxWidth().padding(Space.xl),
            verticalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            Text(t("Mac'te Nabız açık ve aynı Wi-Fi'de olmalı"), style = NabizType.headline, color = c.text)
            Text(statusLine(link), style = NabizType.body, color = c.textSecondary)
        } }
        if (link.phase == LinkPhase.SEARCHING || link.phase == LinkPhase.IDLE) FoundList(found, pinnedId, onConnect, onRescan)
        return
    }
    val cpu = s.cpu
    val mem = s.mem
    val memPct = mem?.let { Format.percent(it.used, it.total) }
    val disk = s.disk
    val diskPct = disk?.let { Format.percent(it.used, it.total) }
    val b = s.battery
    val bColor = if ((b?.level ?: 100) <= 20 && b?.charging != true) c.bad else if (b?.charging == true) c.good else c.accent
    Pair2(
        { m -> RingTile("CPU", cpu?.total?.let { it / 100f }, cpu?.let { Ceviri.yuzde(it.total) } ?: none, levelColor(cpu?.total, 75, 90), m, detail = link.macName) },
        { m -> RingTile(t("Bellek"), memPct?.let { it / 100f }, memPct?.let { Ceviri.yuzde(it) } ?: none, levelColor(memPct, 75, 90), m, detail = mem?.let { Format.bytes(it.used) + " / " + Format.bytes(it.total) }) },
    )
    Pair2(
        { m -> RingTile("Disk", diskPct?.let { it / 100f }, diskPct?.let { Ceviri.yuzde(it) } ?: none, levelColor(diskPct, 75, 90), m, detail = disk?.let { Format.bytes(it.used) + " / " + Format.bytes(it.total) }) },
        { m ->
            RingTile(
                t("Pil"), b?.level?.let { it / 100f }, b?.let { Ceviri.yuzde(it.level) } ?: none, bColor, m,
                detail = b?.let { (if (it.charging) t("Şarj oluyor") else t("Pilde")) + (it.minutes?.let { mn -> " · " + t("%1\$s dk", mn) } ?: "") },
                detailIcon = if (b?.charging == true) com.nabiz.android.R.drawable.ic_bolt else null,
            )
        },
    )
    val cpuH by history.macCpuSeries.collectAsState()
    val memH by history.macMemory.collectAsState()
    Pair2(
        { m -> SparkTile("CPU", cpuH, levelColor(cpu?.total, 75, 90), m) },
        { m -> SparkTile(t("Bellek"), memH, levelColor(memPct, 75, 90), m) },
    )
    androidx.compose.animation.AnimatedVisibility(cpu != null && cpu.cores.isNotEmpty()) {
        if (cpu != null) Tile(
            t("Çekirdekler"), Ceviri.yuzde(cpu.total), Modifier.fillMaxWidth(),
            sub = if (link.macState?.kilitli == true) t("Kilitli") else null,
            content = { CoreBars(cpu.cores, cpu.perfCores, cpu.effCores) },
        )
    }
    Pair2(
        { m -> Tile("GPU", s.gpu?.let { Ceviri.yuzde(it) } ?: none, m, bar = s.gpu, barColor = levelColor(s.gpu, 70, 90)) },
        { m -> Tile(t("Çalışma süresi"), s.uptime?.let { Format.uptime(it) } ?: none, m) },
    )
    val sensor = s.sensor?.takeIf { !it.isEmpty }
    androidx.compose.animation.AnimatedVisibility(sensor != null) { sensor?.let { SensorTile(it) } }
    Tile(t("Ağ"), s.net?.let { "↓ " + Format.rate(it.down) } ?: none, Modifier.fillMaxWidth(), sub = s.net?.let { "↑ " + Format.rate(it.up) })
    Text(
        t("Son güncelleme ") + DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date(link.macSnapAt)) + " · " + viaLabel(link.via),
        style = NabizType.caption, color = c.textTertiary,
    )
    // Duzeltme spesifikasyonu C: tek kural tablosu (bildirim kartiyla ayni).
    MacDurumDugmeleri(link, onCmd)
    // Bolum 18.5: Mac'te calan medyayi telefondan yonet (Mac'in calan bilgisi okunamaz, yalniz kumanda).
    MacMedyaKumanda(onMedya)
    // Bolum 22.3: telefonu Mac kumandasi olarak kullan (touchpad, klavye, sunum).
    SecondaryButton(t("Kumanda"), Modifier.fillMaxWidth()) { onKumanda() }
    // Bolum 23.2 / 23.3: Mac'in dosyalari ve Mac ekrani (Mac'te ilgili ayar acik olmali; kapaliysa ekranda aciklama).
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
        SecondaryButton(t("Mac'in dosyaları"), Modifier.weight(1f)) { onMacDosya() }
        SecondaryButton(t("Mac ekranı"), Modifier.weight(1f)) { onMacEkran() }
    }
}

/** Ilk Mac verisi beklenirken: dolu ekranla ayni karolar `--` ile (halka bos), yukseklik sabit. */
@Composable
private fun MacSkeleton(macName: String?) {
    val t = MaterialTheme.nabiz.textTertiary
    Pair2(
        { m -> RingTile("CPU", null, none, t, m, detail = macName) },
        { m -> RingTile(t("Bellek"), null, none, t, m) },
    )
    Pair2(
        { m -> RingTile("Disk", null, none, t, m) },
        { m -> RingTile(t("Pil"), null, none, t, m) },
    )
    Text(t("Bağlı, ilk veri bekleniyor"), style = NabizType.caption, color = t)
}

private fun sourceLabel(s: MacSource) = when (s) {
    MacSource.LAN -> t("Yerel ağ")
    MacSource.HOTSPOT -> "Hotspot"
    MacSource.LAST -> t("Son adres")
}

/** Bagli degilken bulunan Mac'ler; dokununca o Mac'e baglanir (pinliyse yalniz pinli Mac). */
@Composable
private fun FoundList(found: List<MacService>, pinnedId: String?, onConnect: (String) -> Unit, onRescan: () -> Unit) {
    val c = MaterialTheme.nabiz
    SectionLabel(t("Bulunan Mac'ler"))
    GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) { Column(Modifier.fillMaxWidth()) {
        if (found.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(t("Aranıyor…"), style = NabizType.rowTitle, color = c.text)
                Text(t("Mac ve telefon aynı Wi‑Fi'da ya da Mac telefonun hotspot'unda olmalı"), style = NabizType.caption, color = c.textSecondary)
            }
        } else found.forEachIndexed { i, m ->
            val ok = pinnedId == null || pinnedId == m.id
            if (i > 0) Box(Modifier.fillMaxWidth().padding(start = Space.lg).height(1.dp).background(c.separator))
            Column(
                Modifier.fillMaxWidth().heightIn(min = 52.dp).pressable(0.98f, ok) { onConnect(m.id) }.padding(horizontal = Space.lg, vertical = Space.md),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(m.name, style = NabizType.rowTitle, color = if (ok) c.text else c.textTertiary)
                Text((m.host.hostAddress ?: "") + ":" + m.port + " · " + sourceLabel(m.source), style = NabizType.caption, color = c.textSecondary)
            }
        }
    } }
    SecondaryButton(t("Yeniden ara"), Modifier.fillMaxWidth(), onClick = onRescan)
}

private fun statusLine(l: LinkState): String = when (l.phase) {
    LinkPhase.IDLE -> t("Başlatılıyor")
    LinkPhase.SEARCHING -> reasonText(l.reason, l.peerVersion) ?: t("Mac aranıyor…")
    LinkPhase.CONNECTING -> t("Bağlanılıyor") + (l.macName?.let { ": $it" } ?: "")
    LinkPhase.AWAIT_SAS -> t("Eşleşme kodu onayı bekleniyor")
    LinkPhase.READY -> t("Bağlı, ilk veri bekleniyor")
}

/** Halkali karonun yaninda duran Ag karosu: Mac'teki gibi ortali baslik, ortada iki satir hiz. */
@Composable
private fun NetTile(down: Long?, up: Long?, modifier: Modifier) {
    val c = MaterialTheme.nabiz
    GlassSurface(modifier) { Column(
        Modifier.fillMaxSize().padding(vertical = Space.lg, horizontal = Space.md),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        TileTitle(t("Ağ"))
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text("↓ " + (down?.let { Format.rate(it) } ?: none), style = NabizType.headline.copy(fontFeatureSettings = "tnum"), color = c.text, maxLines = 1)
            Text("↑ " + (up?.let { Format.rate(it) } ?: none), style = NabizType.rowTitle.copy(fontFeatureSettings = "tnum"), color = c.textSecondary, maxLines = 1)
        }
        Text(" ", style = NabizType.caption)
    } }
}

/** Mac "Sensörler" karosu: sıcaklık, fan devri, güç. Okunamayan alt değer `--`; hiç sensör yoksa çağrılmaz. */
@Composable
private fun SensorTile(sn: SensorStats) {
    val c = MaterialTheme.nabiz
    GlassSurface(Modifier.fillMaxWidth()) { Column(
        Modifier.fillMaxWidth().padding(Space.lg),
        verticalArrangement = Arrangement.spacedBy(Space.xs),
    ) {
        TileTitle(t("Sensörler"))
        Text(t("Sıcaklık ") + (sn.sicaklik?.let { Format.temp(it) } ?: none), style = NabizType.rowTitle, color = if ((sn.sicaklik ?: 0.0) >= MacCardModel.HOT_C) c.bad else c.text)
        Text("Fan " + (if (sn.fanRpm.isEmpty()) none else sn.fanRpm.joinToString(" · ") { "$it rpm" }), style = NabizType.rowTitle, color = c.text)
        Text(t("Güç ") + (sn.gucW?.let { String.format(java.util.Locale.US, "%.1f W", it) } ?: none), style = NabizType.rowTitle, color = c.text)
    } }
}
