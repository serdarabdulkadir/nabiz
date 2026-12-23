package com.nabiz.android.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.Row
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.nabiz.android.ui.theme.NabizMotion
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/** Halka: iz rengi track, 6 dp yuvarlak uclu yay; deger degisince 0,5 sn duzgun dolar. Renk anlam icin (accent / uyari / kritik). */
@Composable
fun Ring(fraction: Float?, color: Color, modifier: Modifier = Modifier, size: Dp = 76.dp, content: @Composable () -> Unit = {}) {
    val track = MaterialTheme.nabiz.track
    val f by animateFloatAsState((fraction ?: 0f).coerceIn(0f, 1f), NabizMotion.ring(), label = "ring")
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val w = 6.dp.toPx()
            val inset = w / 2
            val arc = Size(this.size.width - w, this.size.height - w)
            drawArc(track, 0f, 360f, false, Offset(inset, inset), arc, style = Stroke(w))
            if (f > 0.001f) drawArc(color, -90f, 360f * f, false, Offset(inset, inset), arc, style = Stroke(w, cap = StrokeCap.Round))
        }
        content()
    }
}

/** Rakam degisince dikey kayarak gecer. */
@Composable
fun AnimatedNumber(text: String, style: androidx.compose.ui.text.TextStyle, color: Color, modifier: Modifier = Modifier) {
    AnimatedContent(
        targetState = text, modifier = modifier,
        transitionSpec = {
            (slideInVertically(Motion.spring()) { it / 2 } + fadeIn(Motion.spring()))
                .togetherWith(slideOutVertically(Motion.spring()) { -it / 2 } + fadeOut(Motion.spring()))
                .using(SizeTransform(clip = false))
        },
        label = "num",
    ) { t -> Text(t, style = style, color = color, textAlign = TextAlign.Center, maxLines = 1) }
}

/** Mac RingTile karsiligi: baslik, halka (ortada buyuk, murekkep renginde deger), alt satir. Cam yuzey. */
@Composable
fun RingTile(
    title: String, fraction: Float?, value: String, color: Color, modifier: Modifier = Modifier,
    detail: String? = null, detailIcon: Int? = null,
) {
    val c = MaterialTheme.nabiz
    GlassSurface(modifier) {
        Column(
            Modifier.fillMaxWidth().padding(vertical = Space.lg, horizontal = Space.md)
                .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(title, value, detail).joinToString(", ") },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            TileTitle(title)
            Ring(fraction, color) { AnimatedNumber(value, NabizType.ringValue, if (fraction == null) c.textTertiary else c.text) }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.xs, Alignment.CenterHorizontally), modifier = Modifier.fillMaxWidth()) {
                // Basari (sarj) rengi her zaman simge + metinle.
                if (detailIcon != null) androidx.compose.foundation.Image(
                    androidx.compose.ui.res.painterResource(detailIcon), null, Modifier.size(14.dp),
                    colorFilter = androidx.compose.ui.graphics.ColorFilter.tint(c.good),
                )
                Text(detail ?: " ", style = NabizType.caption, color = if (detailIcon != null) c.good else c.textSecondary, maxLines = 1, textAlign = TextAlign.Center)
            }
        }
    }
}
