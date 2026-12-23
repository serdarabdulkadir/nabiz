package com.nabiz.android.ui

import com.nabiz.android.dil.t
import android.view.HapticFeedbackConstants
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.nabiz.android.NabizApp
import com.nabiz.android.peer.LinkState
import com.nabiz.android.service.MacDugmeKurali
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.delay

/**
 * Mac durum dugmeleri (Kilitle / Uyut / Uyandir): kural tablosu `MacDugmeKurali` (bildirim kartiyla ayni).
 * Basilan dugme hemen "bekliyor" olur; cmd.result ya da mac.state gelince ya da 5 sn sonra eski haline doner.
 */
@Composable
fun MacDurumDugmeleri(link: LinkState, onCmd: (String) -> Unit) {
    val app = LocalContext.current.applicationContext as NabizApp
    val view = LocalView.current
    var bekleyen by remember { mutableStateOf<String?>(null) }
    var basildiAt by remember { mutableLongStateOf(0L) }
    LaunchedEffect(Unit) { app.client.results.collect { bekleyen = null } }
    LaunchedEffect(link.macState) { if (System.currentTimeMillis() - basildiAt > 300) bekleyen = null }
    LaunchedEffect(bekleyen, basildiAt) {
        if (bekleyen == null) return@LaunchedEffect
        delay(MacDugmeKurali.BEKLEME_MS)
        bekleyen = null
    }
    val sonuc = MacDugmeKurali.hesapla(link)
    if (sonuc.eylemler.isEmpty()) return
    Row(Modifier.fillMaxWidth().animateContentSize(), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
        sonuc.eylemler.forEach { e ->
            val ad = MacDugmeKurali.etiket(e)
            val bu = bekleyen == e
            val c = MaterialTheme.nabiz
            Box(
                Modifier.weight(1f).defaultMinSize(minHeight = 48.dp)
                    .background(c.fill, CircleShape)
                    .pressable(0.96f, bekleyen == null) {
                        view.performHapticFeedback(HapticFeedbackConstants.CONFIRM)
                        bekleyen = e; basildiAt = System.currentTimeMillis(); onCmd(e)
                    }
                    .semantics { role = Role.Button; contentDescription = if (bu) t("%1\$s, bekleniyor", ad) else ad; liveRegion = LiveRegionMode.Polite }
                    .padding(horizontal = Space.lg, vertical = Space.md),
                contentAlignment = Alignment.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.xs)) {
                    if (bu) CircularProgressIndicator(Modifier.size(14.dp), color = c.accent, strokeWidth = 2.dp)
                    Text(
                        ad, style = NabizType.control.copy(fontWeight = FontWeight.SemiBold),
                        color = if (bekleyen == null || bu) c.text else c.textTertiary, maxLines = 1, textAlign = TextAlign.Center,
                    )
                }
            }
        }
    }
}

/** Mac medya kumandasi (bolum 18.5): cam karo, ortada buyuk oynat/duraklat, iki yanda onceki/sonraki, altta ses -/+. */
@Composable
fun MacMedyaKumanda(onMedya: (String) -> Unit) {
    val c = MaterialTheme.nabiz
    val view = LocalView.current
    fun bas(e: String) { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onMedya(e) }
    GlassSurface(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.md)) {
            TileTitle(t("Mac medya"))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
                MedyaDugme(t("Önceki parça"), 56.dp, c.fill, { bas("onceki") }) { onceki(it) }
                MedyaDugme(t("Oynat ya da duraklat"), 72.dp, c.accent, { bas("degistir") }, ikonRenk = c.onAccent) { oynatDuraklat(it) }
                MedyaDugme(t("Sonraki parça"), 56.dp, c.fill, { bas("sonraki") }) { sonraki(it) }
            }
            Row(
                Modifier.fillMaxWidth().background(c.fill, CircleShape).padding(horizontal = Space.xs),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                MedyaDugme(t("Sesi kıs"), 48.dp, Color.Transparent, { bas("ses-") }) { ses(it, arti = false) }
                Text(t("Ses"), style = NabizType.control, color = c.textSecondary, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
                MedyaDugme(t("Sesi aç"), 48.dp, Color.Transparent, { bas("ses+") }) { ses(it, arti = true) }
            }
        }
    }
}

@Composable
private fun MedyaDugme(ad: String, boy: Dp, zemin: Color, onClick: () -> Unit, ikonRenk: Color = MaterialTheme.nabiz.text, ciz: DrawScope.(Color) -> Unit) {
    Box(
        Modifier.size(boy).heightIn(min = 48.dp).background(zemin, CircleShape).pressable(0.92f) { onClick() }
            .semantics { role = Role.Button; contentDescription = ad },
        contentAlignment = Alignment.Center,
    ) { Canvas(Modifier.size(boy * 0.4f)) { ciz(ikonRenk) } }
}

private fun DrawScope.ucgen(x0: Float, x1: Float, renk: Color) {
    val h = size.height
    drawPath(Path().apply { moveTo(x0, 0f); lineTo(x1, h / 2f); lineTo(x0, h); close() }, renk)
}

private fun DrawScope.oynatDuraklat(r: Color) {
    val w = size.width; val h = size.height
    ucgen(0f, w * 0.52f, r)
    drawRect(r, Offset(w * 0.64f, 0f), androidx.compose.ui.geometry.Size(w * 0.12f, h))
    drawRect(r, Offset(w * 0.88f, 0f), androidx.compose.ui.geometry.Size(w * 0.12f, h))
}

private fun DrawScope.onceki(r: Color) {
    val w = size.width
    drawRect(r, Offset(0f, 0f), androidx.compose.ui.geometry.Size(w * 0.12f, size.height))
    ucgen(w, w * 0.16f, r)
}

private fun DrawScope.sonraki(r: Color) {
    val w = size.width
    ucgen(0f, w * 0.84f, r)
    drawRect(r, Offset(w * 0.88f, 0f), androidx.compose.ui.geometry.Size(w * 0.12f, size.height))
}

private fun DrawScope.ses(r: Color, arti: Boolean) {
    val w = size.width; val h = size.height; val k = w * 0.12f
    drawLine(r, Offset(w * 0.15f, h / 2), Offset(w * 0.85f, h / 2), k, StrokeCap.Round)
    if (arti) drawLine(r, Offset(w / 2, h * 0.15f), Offset(w / 2, h * 0.85f), k, StrokeCap.Round)
}
