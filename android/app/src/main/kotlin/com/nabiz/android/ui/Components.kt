package com.nabiz.android.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.getValue
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/** Anlam rengi yalniz kritik/uyari degerde; normalde vurgu rengi. */
@Composable
fun levelColor(pct: Int?, warnAt: Int, badAt: Int): Color = when {
    pct == null -> MaterialTheme.nabiz.textTertiary
    pct >= badAt -> MaterialTheme.nabiz.bad
    pct >= warnAt -> MaterialTheme.nabiz.warn
    else -> MaterialTheme.nabiz.accent
}

@Composable
fun Segmented(options: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    val c = MaterialTheme.nabiz
    val haptic = LocalHapticFeedback.current
    val pad = 4.dp
    val sel = com.nabiz.android.ui.theme.NabizGlass.selection
    // Cam kap; secili oge camin icindeki kapsul (cam ustunde cam yok).
    GlassSurface(modifier.fillMaxWidth(), shape = CircleShape) {
        BoxWithConstraints(Modifier.fillMaxWidth().padding(pad)) {
            val segW = maxWidth / options.size
            val x by animateDpAsState(segW * selected, Motion.spring(), label = "seg")
            Box(Modifier.offset(x = x).width(segW).height(40.dp).background(sel, CircleShape))
            Row(Modifier.fillMaxWidth().selectableGroup()) {
                options.forEachIndexed { i, label ->
                    val on = i == selected
                    val tint by animateColorAsState(if (on) c.text else c.textSecondary, Motion.spring(), label = "segText")
                    Box(
                        Modifier.weight(1f).height(40.dp)
                            .semantics { this.selected = on; role = Role.Tab }
                            .pressable(0.96f) {
                                if (!on) {
                                    haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                                    onSelect(i)
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(label, style = NabizType.control.copy(fontWeight = if (on) FontWeight.Bold else FontWeight.Medium, fontFeatureSettings = "tnum"), color = tint, maxLines = 1)
                    }
                }
            }
        }
    }
}

/** Karo basligi: sentence case, ikincil renk (BUYUK HARF yok). */
@Composable
fun TileTitle(text: String, modifier: Modifier = Modifier) {
    Text(text, style = NabizType.micro, color = MaterialTheme.nabiz.textSecondary, maxLines = 1, modifier = modifier)
}

/** Karo: baslik, buyuk deger, alt satir, istege bagli ince ilerleme cubugu. Cam yuzey. */
@Composable
fun Tile(
    title: String, value: String, modifier: Modifier = Modifier,
    sub: String? = null, bar: Int? = null, barColor: Color = MaterialTheme.nabiz.accent,
    content: (@Composable () -> Unit)? = null,
) {
    val c = MaterialTheme.nabiz
    GlassSurface(modifier) {
        // Alt satir / cubuk gelip gidince karo yumusak buyur.
        Column(Modifier.fillMaxWidth().animateContentSize(Motion.spring()).padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
            TileTitle(title)
            AnimatedNumber(value, NabizType.numLarge, c.text, Modifier.align(Alignment.Start))
            if (sub != null) Text(sub, style = NabizType.caption, color = c.textSecondary)
            if (bar != null) {
                val f by animateFloatAsState(bar.coerceIn(0, 100) / 100f, com.nabiz.android.ui.theme.NabizMotion.ring(), label = "bar")
                Box(Modifier.padding(top = Space.xs).fillMaxWidth().height(4.dp).background(c.track, CircleShape)) {
                    Box(Modifier.fillMaxWidth(f).fillMaxHeight().background(barColor, CircleShape))
                }
            }
            content?.invoke()
        }
    }
}

/** Cekirdek cubuklari: ince ve sakin; P ve E ayri gruplanir. Renk yalniz esikte (uyari / kritik), normalde accent. */
@Composable
fun CoreBars(cores: List<Int>, perf: Int?, eff: Int?) {
    val c = MaterialTheme.nabiz
    val p = perf ?: 0
    val e = eff ?: 0
    val groups: List<Pair<String, List<Int>>> =
        // Mac (host_processor_info) once verimlilik (E), sonra performans (P) cekirdeklerini yollar.
        if (p > 0 && e > 0 && p + e <= cores.size) listOf("P" to cores.drop(e).take(p), "E" to cores.take(e))
        else listOf("" to cores)
    Column(Modifier.padding(top = Space.sm), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
        groups.forEach { (label, list) ->
            Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (label.isNotEmpty()) Text(label, style = NabizType.caption, color = c.textTertiary, modifier = Modifier.width(16.dp))
                list.forEach { v ->
                    val f by animateFloatAsState(v.coerceIn(0, 100) / 100f, com.nabiz.android.ui.theme.NabizMotion.ring(), label = "core")
                    Box(Modifier.weight(1f, fill = true).height(28.dp), contentAlignment = Alignment.BottomCenter) {
                        Box(Modifier.width(4.dp).fillMaxHeight().background(c.track, CircleShape))
                        Box(Modifier.width(4.dp).fillMaxHeight(f.coerceAtLeast(0.04f)).background(levelColor(v, 75, 90), CircleShape))
                    }
                }
            }
        }
    }
}

/** Bolum basligi: sentence case, 15 sp yari kalin ikincil metin. */
@Composable
fun SectionLabel(text: String) {
    Text(
        text, style = NabizType.body.copy(fontWeight = FontWeight.SemiBold), color = MaterialTheme.nabiz.textSecondary,
        textAlign = TextAlign.Start, modifier = Modifier.padding(start = Space.lg, top = Space.md).semantics { heading() },
    )
}
