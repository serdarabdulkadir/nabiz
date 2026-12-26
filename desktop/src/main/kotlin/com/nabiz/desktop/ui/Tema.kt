package com.nabiz.desktop.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.platform.Font
import androidx.compose.ui.unit.sp

/** docs/tasarim-sistemi.html renkleri. Cam yerine yari saydam yuzey (`cam`) + ince kenar (`kenar`). */
@Immutable
data class Renkler(
    val bg: Color, val sf: Color, val sf2: Color, val line: Color,
    val ink: Color, val ink2: Color, val ink3: Color,
    val acc: Color, val on: Color, val accs: Color,
    val su: Color, val wa: Color, val cr: Color,
    val track: Color, val cam: Color, val kenar: Color,
)

val Koyu = Renkler(
    bg = Color(0xFF0B0F11), sf = Color(0xFF13191C), sf2 = Color(0xFF1B2226), line = Color(0xFF29333A),
    ink = Color(0xFFEEF3F4), ink2 = Color(0xFF9CA8AD), ink3 = Color(0xFF808D94),
    acc = Color(0xFF3EA26B), on = Color(0xFF03170C), accs = Color(0xFF173326),
    su = Color(0xFF7CB7FF), wa = Color(0xFFF6BC4E), cr = Color(0xFFFF8A80),
    track = Color(0x1FEEF3F4), cam = Color(0x85182024), kenar = Color(0x1AFFFFFF),
)

val Acik = Renkler(
    bg = Color(0xFFF2F5F6), sf = Color(0xFFFFFFFF), sf2 = Color(0xFFE8EDEF), line = Color(0xFFD5DDE0),
    ink = Color(0xFF0D1416), ink2 = Color(0xFF4E5B61), ink3 = Color(0xFF5E6B72),
    acc = Color(0xFF217A50), on = Color(0xFFFFFFFF), accs = Color(0xFFDCEBE2),
    su = Color(0xFF1D63C4), wa = Color(0xFF8A5300), cr = Color(0xFFC02A35),
    track = Color(0x1A0D1416), cam = Color(0x99FFFFFF), kenar = Color(0x140D1416),
)

val LocalRenk = staticCompositionLocalOf { Koyu }

val Manrope: FontFamily by lazy {
    try {
        FontFamily(
            manrope(FontWeight.Normal), manrope(FontWeight.Medium),
            manrope(FontWeight.SemiBold), manrope(FontWeight.Bold),
        )
    } catch (_: Throwable) { FontFamily.SansSerif }
}

@Composable
fun NabizTema(tema: String, content: @Composable () -> Unit) {
    val dark = when (tema) { "koyu" -> true; "acik" -> false; else -> isSystemInDarkTheme() }
    val r = if (dark) Koyu else Acik
    val base = TextStyle(fontFamily = Manrope, color = r.ink)
    val typo = Typography(
        titleLarge = base.copy(fontSize = 20.sp, fontWeight = FontWeight.Bold),
        titleMedium = base.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
        bodyMedium = base.copy(fontSize = 14.sp),
        bodySmall = base.copy(fontSize = 12.sp, color = r.ink2),
        labelLarge = base.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
    )
    val scheme = if (dark) darkColorScheme(primary = r.acc, onPrimary = r.on, background = r.bg, surface = r.sf, onSurface = r.ink, onBackground = r.ink)
    else lightColorScheme(primary = r.acc, onPrimary = r.on, background = r.bg, surface = r.sf, onSurface = r.ink, onBackground = r.ink)
    androidx.compose.runtime.CompositionLocalProvider(LocalRenk provides r) {
        MaterialTheme(colorScheme = scheme, typography = typo, content = content)
    }
}

/** Manrope degisken yazi tipi: agirlik acikca verilmezse masaustunde en ince hali cizilir. */
@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
private fun manrope(w: FontWeight) =
    Font("manrope.ttf", w, variationSettings = FontVariation.Settings(FontVariation.weight(w.weight)))
