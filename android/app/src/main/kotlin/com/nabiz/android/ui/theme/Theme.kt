package com.nabiz.android.ui.theme

import android.app.Activity
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import com.nabiz.android.R

/**
 * Nabiz tasarim sistemi (docs/tasarim-sistemi.html) renk tokenlari. Alan adlari korunur:
 * card = surface, fill = surfaceRaised, good = success (mavi, her zaman simge + metinle), warn = warning, bad = critical.
 */
class NabizColors(
    val bg: Color, val card: Color, val fill: Color, val separator: Color,
    val text: Color, val textSecondary: Color, val textTertiary: Color,
    val accent: Color, val onAccent: Color,
    val good: Color, val warn: Color, val bad: Color,
    val dark: Boolean,
    val accentSoft: Color = accent.copy(alpha = 0.16f),
    val track: Color = text.copy(alpha = 0.12f),
    val glass: NabizGlassTokens = NabizGlassTokens.Dark,
)

/** Cam (Liquid Glass karsiligi) tokenlari. */
class NabizGlassTokens(
    val fill: Color, val solid: Color, val rim: Color, val rimTop: Color, val tint: Color, val selection: Color, val shadow: Color,
) {
    companion object {
        val Dark = NabizGlassTokens(
            fill = Color(0x85182024), solid = Color(0xFF1A2226), rim = Color(0x1AFFFFFF), rimTop = Color(0x38FFFFFF),
            tint = Color(0x0F3EA26B), selection = Color(0x24EEF3F4), shadow = Color(0x38000000),
        )
        val Light = NabizGlassTokens(
            fill = Color(0x99FFFFFF), solid = Color(0xFFF7F9FA), rim = Color(0x140D1416), rimTop = Color(0xE6FFFFFF),
            tint = Color(0x0D217A50), selection = Color(0x140D1416), shadow = Color(0x140D1416),
        )
    }
}

private val LightPalette = NabizColors(
    bg = Color(0xFFF2F5F6), card = Color(0xFFFFFFFF), fill = Color(0xFFE8EDEF), separator = Color(0xFFD5DDE0),
    text = Color(0xFF0D1416), textSecondary = Color(0xFF4E5B61), textTertiary = Color(0xFF5E6B72),
    accent = Color(0xFF217A50), onAccent = Color(0xFFFFFFFF),
    good = Color(0xFF1D63C4), warn = Color(0xFF8A5300), bad = Color(0xFFC02A35),
    dark = false,
    accentSoft = Color(0xFFDCEBE2), track = Color(0x1A0D1416), glass = NabizGlassTokens.Light,
)

private val DarkPalette = NabizColors(
    bg = Color(0xFF0B0F11), card = Color(0xFF13191C), fill = Color(0xFF1B2226), separator = Color(0xFF29333A),
    text = Color(0xFFEEF3F4), textSecondary = Color(0xFF9CA8AD), textTertiary = Color(0xFF808D94),
    accent = Color(0xFF3EA26B), onAccent = Color(0xFF03170C),
    good = Color(0xFF7CB7FF), warn = Color(0xFFF6BC4E), bad = Color(0xFFFF8A80),
    dark = true,
    accentSoft = Color(0xFF173326), track = Color(0x1FEEF3F4), glass = NabizGlassTokens.Dark,
)

val LocalNabizColors = staticCompositionLocalOf { DarkPalette }

/** Cam tokenlari: `NabizGlass.fill` vb. temaya gore cozulur. */
object NabizGlass {
    val blur = 24.dp
    val fill: Color @Composable get() = LocalNabizColors.current.glass.fill
    val solid: Color @Composable get() = LocalNabizColors.current.glass.solid
    val rim: Color @Composable get() = LocalNabizColors.current.glass.rim
    val rimTop: Color @Composable get() = LocalNabizColors.current.glass.rimTop
    val tint: Color @Composable get() = LocalNabizColors.current.glass.tint
    val selection: Color @Composable get() = LocalNabizColors.current.glass.selection
}

/** Esmerkezli koseler: panel 34 = karo 22 + 12. Hap, dugme, anahtar kapsul. Eski adlar (sm/md/item/lg) korunur. */
object NabizShape {
    val panel = 34.dp
    val tile = 22.dp
    val group = 18.dp
    val card = 16.dp
    val control = 12.dp
    val row = 10.dp
    val sm = 8.dp
    val md = control
    val item = control
    val lg = tile
}

/** Bosluk ritmi: 4 tabanli. */
object Space {
    val xs = 4.dp
    val sm = 8.dp
    val md = 12.dp
    val lg = 16.dp
    val xl = 20.dp
    val xxl = 24.dp
    val xxxl = 32.dp
}

/** Manrope (OFL, res/font/manrope.ttf degisken yazi): 400-800 agirliklar degisken eksenle. */
@OptIn(ExperimentalTextApi::class)
private fun manrope(w: Int) = Font(
    R.font.manrope, FontWeight(w),
    variationSettings = FontVariation.Settings(FontVariation.weight(w)),
)

val Manrope = FontFamily(manrope(400), manrope(500), manrope(600), manrope(700), manrope(800))

object NabizType {
    private const val TNUM = "tnum"
    val display = TextStyle(fontFamily = Manrope, fontSize = 34.sp, lineHeight = 41.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = (-0.6).sp)
    val pageTitle = display
    val title = TextStyle(fontFamily = Manrope, fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)
    val headline = TextStyle(fontFamily = Manrope, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold)
    val rowTitle = TextStyle(fontFamily = Manrope, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.Medium)
    val body = TextStyle(fontFamily = Manrope, fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.Normal)
    val control = TextStyle(fontFamily = Manrope, fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.Medium)
    val caption = TextStyle(fontFamily = Manrope, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Normal, fontFeatureSettings = TNUM)
    /** Karo / bolum basligi: sentence case, 13 sp orta agirlik (eski BUYUK HARF etiketin yerine). */
    val micro = TextStyle(fontFamily = Manrope, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium, fontFeatureSettings = TNUM)
    val numLarge = TextStyle(fontFamily = Manrope, fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = TNUM)
    val ringValue = TextStyle(fontFamily = Manrope, fontSize = 17.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = TNUM)
    val code = TextStyle(fontFamily = Manrope, fontSize = 36.sp, lineHeight = 44.sp, fontWeight = FontWeight.Bold, letterSpacing = 6.sp, fontFeatureSettings = TNUM)
}

/** Hareket tokenlari: yay 0,35 sn / 0,82 sonum; halka 0,5 sn duzgun. */
object NabizMotion {
    const val DAMPING = 0.82f
    const val STIFFNESS = 322f
    fun <T> spring() = spring<T>(dampingRatio = DAMPING, stiffness = STIFFNESS)
    fun <T> ring() = tween<T>(500, easing = FastOutSlowInEasing)
    /** Az hareket: yalniz opaklik, 0,2 sn. */
    fun <T> reduced() = tween<T>(200)
}

val MaterialTheme.nabiz: NabizColors
    @Composable get() = LocalNabizColors.current

@Composable
fun NabizTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val p = if (dark) DarkPalette else LightPalette
    val scheme = if (dark) {
        darkColorScheme(
            primary = p.accent, onPrimary = p.onAccent, primaryContainer = p.accentSoft, onPrimaryContainer = p.text,
            secondary = p.accent, onSecondary = p.onAccent,
            background = p.bg, onBackground = p.text,
            surface = p.card, onSurface = p.text, surfaceVariant = p.fill, onSurfaceVariant = p.textSecondary,
            surfaceContainer = p.card, surfaceContainerHigh = p.fill, surfaceContainerHighest = p.fill,
            outline = p.separator, outlineVariant = p.separator, error = p.bad,
        )
    } else {
        lightColorScheme(
            primary = p.accent, onPrimary = p.onAccent, primaryContainer = p.accentSoft, onPrimaryContainer = p.text,
            secondary = p.accent, onSecondary = p.onAccent,
            background = p.bg, onBackground = p.text,
            surface = p.card, onSurface = p.text, surfaceVariant = p.fill, onSurfaceVariant = p.textSecondary,
            surfaceContainer = p.card, surfaceContainerHigh = p.fill, surfaceContainerHighest = p.fill,
            outline = p.separator, outlineVariant = p.separator, error = p.bad,
        )
    }
    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as? Activity)?.window ?: return@SideEffect
            val ctl = WindowCompat.getInsetsController(window, view)
            ctl.isAppearanceLightStatusBars = !dark
            ctl.isAppearanceLightNavigationBars = !dark
        }
    }
    val base = Typography()
    val typo = Typography(
        displayLarge = base.displayLarge.copy(fontFamily = Manrope), displayMedium = base.displayMedium.copy(fontFamily = Manrope),
        displaySmall = base.displaySmall.copy(fontFamily = Manrope), headlineLarge = base.headlineLarge.copy(fontFamily = Manrope),
        headlineMedium = base.headlineMedium.copy(fontFamily = Manrope), headlineSmall = NabizType.title,
        titleLarge = NabizType.title, titleMedium = NabizType.headline, titleSmall = NabizType.control,
        bodyLarge = NabizType.body, bodyMedium = NabizType.body, bodySmall = NabizType.caption,
        labelLarge = NabizType.control.copy(fontWeight = FontWeight.SemiBold), labelMedium = NabizType.caption, labelSmall = NabizType.caption,
    )
    CompositionLocalProvider(LocalNabizColors provides p) {
        MaterialTheme(
            colorScheme = scheme,
            typography = typo,
            shapes = Shapes(
                small = RoundedCornerShape(NabizShape.row),
                medium = RoundedCornerShape(NabizShape.control),
                large = RoundedCornerShape(NabizShape.tile),
                extraLarge = RoundedCornerShape(NabizShape.panel),
            ),
            content = content,
        )
    }
}
