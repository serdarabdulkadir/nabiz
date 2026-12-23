package com.nabiz.android.ui

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.Teshis
import com.nabiz.android.peer.TeshisDurum
import com.nabiz.android.peer.TeshisEylem
import com.nabiz.android.peer.TeshisGirdi
import com.nabiz.android.service.MacCardModel
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.delay

private const val SURUM_SAYFASI = "https://github.com/serdarabdulkadir/nabiz/releases/latest"

/** Bolum 24.4: ana ekran ustunde tek satir baglanti durumu + gerekirse tek dokunus cozum. */
@Composable
fun TeshisSatiri(vm: MainViewModel, onQr: () -> Unit, modifier: Modifier = Modifier) {
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    val link by vm.link.collectAsStateWithLifecycle()
    val pinned by vm.pinned.collectAsStateWithLifecycle()
    val uzak by vm.uzakEnabled.collectAsStateWithLifecycle()
    var wifi by remember { mutableStateOf(true) }
    var ag by remember { mutableStateOf(true) }
    var pilKisitli by remember { mutableStateOf(false) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                wifi = vm.wifiVar(); ag = vm.agVar(); pilKisitli = !BackgroundAccess.batteryUnrestricted(ctx)
                delay(3_000)
            }
        }
    }
    val sonuc = Teshis.karar(TeshisGirdi(link.phase, link.via, link.reason, pinned != null, wifi, ag, uzak, pilKisitli))
    val metin = Teshis.metin(sonuc, link.rttMs.takeIf { link.phase == LinkPhase.READY }, MacCardModel.sleepingText(link.lastSeenAt))
    val renk = when (sonuc.durum) {
        TeshisDurum.BAGLI_YEREL, TeshisDurum.BAGLI_UZAK -> c.accent
        TeshisDurum.BAGLANIYOR -> c.textTertiary
        TeshisDurum.YOK -> c.warn
    }
    Row(
        modifier.fillMaxWidth().heightIn(min = 48.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Box(Modifier.size(8.dp).background(renk, CircleShape).clearAndSetSemantics { })
        Text(metin, style = NabizType.caption, color = c.textSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        // Play surumunde harici indirme baglantisi (GitHub) gosterilmez.
        Teshis.eylemMetni(sonuc)?.takeIf { sonuc.eylem != TeshisEylem.GUNCELLE || com.nabiz.android.Surum.disGuncellemeVar }?.let { e ->
            PillAction(e) {
                when (sonuc.eylem) {
                    TeshisEylem.QR_BAGLA -> onQr()
                    TeshisEylem.UZAK_AC -> vm.setUzakEnabled(true)
                    TeshisEylem.WIFI_AC -> ac(ctx, if (Build.VERSION.SDK_INT >= 29) Intent(Settings.Panel.ACTION_WIFI) else Intent(Settings.ACTION_WIFI_SETTINGS))
                    TeshisEylem.PIL_DUZELT -> BackgroundAccess.requestBattery(ctx)
                    TeshisEylem.GUNCELLE -> ac(ctx, Intent(Intent.ACTION_VIEW, Uri.parse(SURUM_SAYFASI)))
                    TeshisEylem.YENIDEN_ARA -> vm.rescan()
                    TeshisEylem.YOK -> {}
                }
            }
        }
    }
}

private fun ac(ctx: android.content.Context, i: Intent) {
    try { ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) { }
}
