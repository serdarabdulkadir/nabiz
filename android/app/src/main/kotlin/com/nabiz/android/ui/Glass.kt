package com.nabiz.android.ui

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.nabiz.android.ui.theme.LocalNabizColors
import com.nabiz.android.ui.theme.NabizGlass
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/**
 * Surekli egri kose (squircle): kose egrisi kenardan 1,28 r once baslar, kontrol noktalari kenar uzerinde.
 * Tasarim sistemindeki `.continuous` kosenin Compose karsiligi.
 */
class SquircleShape(private val radius: Dp) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val k = (with(density) { radius.toPx() } * 1.28f).coerceAtMost(minOf(size.width, size.height) / 2f)
        val c = k * 0.38f
        val w = size.width
        val h = size.height
        val p = Path().apply {
            moveTo(k, 0f)
            lineTo(w - k, 0f)
            cubicTo(w - c, 0f, w, c, w, k)
            lineTo(w, h - k)
            cubicTo(w, h - c, w - c, h, w - k, h)
            lineTo(k, h)
            cubicTo(c, h, 0f, h - c, 0f, h - k)
            lineTo(0f, k)
            cubicTo(0f, c, c, 0f, k, 0f)
            close()
        }
        return Outline.Generic(p)
    }
}

/** Tek kaynak sekiller (NabizShape olculeriyle). */
object NabizShapes {
    val panel = SquircleShape(NabizShape.panel)
    val tile = SquircleShape(NabizShape.tile)
    val group = SquircleShape(NabizShape.group)
    val card = SquircleShape(NabizShape.card)
    val control = SquircleShape(NabizShape.control)
    val row = SquircleShape(NabizShape.row)
}

private val blurSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

/**
 * Cam yuzeyi (Liquid Glass karsiligi). API 31+: yari saydam glass.fill + accent tonu; API 26-30: glass.solid %94.
 * Kenar: 1 dp glass.rim, ust kenarda glass.rimTop parlak cizgiye gecen ince ton.
 */
@Composable
fun Modifier.nabizGlass(shape: Shape = NabizShapes.tile): Modifier {
    val fill = if (blurSupported) NabizGlass.fill else NabizGlass.solid.copy(alpha = 0.94f)
    val tint = NabizGlass.tint
    val rim = NabizGlass.rim
    val rimTop = NabizGlass.rimTop
    return this
        .clip(shape)
        .background(fill, shape)
        .background(tint, shape)
        .border(1.dp, Brush.verticalGradient(0f to rimTop, 0.18f to rim, 1f to rim), shape)
}

/**
 * Ortak cam bilesen: karo, segment seci, alt sayfa, bildirim karti icin.
 * API 31+ arka katman RenderEffect ile 24 dp bulaniklastirilir (glass.fill katmani); icerik keskin kalir.
 */
@Composable
fun GlassSurface(
    modifier: Modifier = Modifier,
    shape: Shape = NabizShapes.tile,
    contentAlignment: Alignment = Alignment.TopStart,
    content: @Composable BoxScope.() -> Unit,
) {
    val blurPx = NabizGlass.blur
    Box(modifier.clip(shape), contentAlignment = contentAlignment) {
        if (blurSupported) {
            Spacer(
                Modifier.matchParentSize()
                    .graphicsLayer {
                        val r = blurPx.toPx()
                        renderEffect = BlurEffect(r, r, TileMode.Clamp)
                    }
                    .background(LocalNabizColors.current.glass.tint),
            )
        }
        Box(Modifier.matchParentSize().nabizGlass(shape))
        content()
    }
}

/** Birincil dugme: kapsul, accent zemin, en az 48 dp. Ekranda tek birincil. */
@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Box(
        modifier.defaultMinSize(minHeight = 48.dp)
            .background(if (enabled) c.accent else c.fill, CircleShape)
            .pressable(0.96f, enabled, onClick)
            .semantics { role = Role.Button }
            .padding(horizontal = Space.xl, vertical = Space.md),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = NabizType.control.copy(fontWeight = FontWeight.SemiBold), color = if (enabled) c.onAccent else c.textTertiary, textAlign = TextAlign.Center, maxLines = 1)
    }
}

/** Ikincil dugme: birincille ayni yukseklik, surfaceRaised zemin. */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Box(
        modifier.defaultMinSize(minHeight = 48.dp)
            .background(c.fill, CircleShape)
            .pressable(0.96f, enabled, onClick)
            .semantics { role = Role.Button }
            .padding(horizontal = Space.xl, vertical = Space.md),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = NabizType.control.copy(fontWeight = FontWeight.SemiBold), color = if (enabled) c.text else c.textTertiary, textAlign = TextAlign.Center, maxLines = 1)
    }
}

/** Kucuk kapsul eylem (medya kumandasi, yedekle vb.): 48 dp dokunma alani. */
@Composable
fun PillAction(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Box(
        modifier.defaultMinSize(minHeight = 48.dp, minWidth = 48.dp)
            .pressable(0.96f, enabled, onClick)
            .semantics { role = Role.Button },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, style = NabizType.control, color = if (enabled) c.text else c.textTertiary, maxLines = 1,
            modifier = Modifier.background(c.fill, CircleShape).padding(horizontal = Space.md, vertical = Space.sm),
        )
    }
}

/** Anahtar: Material3 Switch, renkler accent / track (tasarim sistemi). */
@Composable
fun NabizSwitch(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val c = MaterialTheme.nabiz
    androidx.compose.material3.Switch(
        checked = checked, onCheckedChange = onCheckedChange, modifier = modifier, enabled = enabled,
        colors = androidx.compose.material3.SwitchDefaults.colors(
            checkedThumbColor = c.onAccent, checkedTrackColor = c.accent, checkedBorderColor = c.accent,
            uncheckedThumbColor = if (c.dark) c.textSecondary else c.card, uncheckedTrackColor = c.fill, uncheckedBorderColor = c.separator,
        ),
    )
}

/** Kaydirici renkleri: etkin kisim accent, iz track. */
@Composable
fun nabizSliderColors() = MaterialTheme.nabiz.let { c ->
    androidx.compose.material3.SliderDefaults.colors(
        thumbColor = c.accent, activeTrackColor = c.accent, inactiveTrackColor = c.track,
        activeTickColor = c.onAccent.copy(alpha = 0.4f), inactiveTickColor = c.textTertiary.copy(alpha = 0.4f),
    )
}
