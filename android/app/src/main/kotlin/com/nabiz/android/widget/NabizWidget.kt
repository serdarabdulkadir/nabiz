package com.nabiz.android.widget

import com.nabiz.android.dil.t
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.updateAll
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.layout.RowScope
import androidx.glance.material3.ColorProviders
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.nabiz.android.MainActivity
import com.nabiz.android.alerts.AlertNotifier

/**
 * Bolum 23.5: ana ekran widget'i (Jetpack Glance). Kucuk: Mac pili + baglanti; orta: CPU / RAM / pil halkalari +
 * "Mac'e gonder" + "Pano". Renkler tasarim sistemi paletinden (ui/theme/Theme.kt), koyu/acik.
 */
class NabizWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Responsive(setOf(KUCUK, ORTA))

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val v = WidgetDepo.oku(context)
        provideContent { GlanceTheme(colors = Renkler) { Icerik(v) } }
    }

    companion object {
        val KUCUK = DpSize(110.dp, 50.dp)
        val ORTA = DpSize(250.dp, 110.dp)

        // Theme.kt LightPalette / DarkPalette ile ayni degerler.
        private val Light = lightColorScheme(
            primary = Color(0xFF217A50), onPrimary = Color.White, background = Color(0xFFF2F5F6), surface = Color(0xFFFFFFFF),
            onSurface = Color(0xFF0D1416), onSurfaceVariant = Color(0xFF4E5B61), secondaryContainer = Color(0xFFDCEBE2),
            onSecondaryContainer = Color(0xFF0D1416), error = Color(0xFFC02A35), outline = Color(0x1A0D1416),
        )
        private val Dark = darkColorScheme(
            primary = Color(0xFF3EA26B), onPrimary = Color(0xFF03170C), background = Color(0xFF0B0F11), surface = Color(0xFF13191C),
            onSurface = Color(0xFFEEF3F4), onSurfaceVariant = Color(0xFF9CA8AD), secondaryContainer = Color(0xFF173326),
            onSecondaryContainer = Color(0xFFEEF3F4), error = Color(0xFFFF8A80), outline = Color(0x1FEEF3F4),
        )
        val Renkler = ColorProviders(light = Light, dark = Dark)

        /** Tum widget orneklerini yeniler (cagiran 1 dk kisitini uygular). */
        suspend fun yenile(ctx: Context, v: WidgetVeri) {
            WidgetDepo.yaz(ctx, v)
            try { NabizWidget().updateAll(ctx) } catch (_: Exception) { }
        }

        internal fun anaIntent(ctx: Context, tab: Int) =
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra(AlertNotifier.EXTRA_TAB, tab)
    }
}

class NabizWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = NabizWidget()
}

@Composable
private fun Icerik(v: WidgetVeri) {
    val ctx = LocalContext.current
    val size = LocalSize.current
    val orta = size.width >= NabizWidget.ORTA.width && size.height >= NabizWidget.ORTA.height
    val koyu = (ctx.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
    val ad = v.ad ?: "Mac"
    val durum = if (v.bagli) t("Bağlı") else t("Bağlı değil")
    Box(
        GlanceModifier.fillMaxSize().background(GlanceTheme.colors.surface).cornerRadius(20.dp).padding(12.dp)
            .clickable(actionStartActivity(NabizWidget.anaIntent(ctx, 1)))
            .semantics { contentDescription = t("%1\$s, %2\$s, pil %3\$s", ad, durum, WidgetVeri.yuzde(v.pil)) },
    ) {
        if (!orta) Kucuk(v, ad, durum, koyu) else Orta(v, ad, durum, koyu)
    }
}

@Composable
private fun Kucuk(v: WidgetVeri, ad: String, durum: String, koyu: Boolean) {
    Row(GlanceModifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        Halka(v.pil, if (v.bagli) RENK_PIL else RENK_SONUK, koyu, 40, WidgetVeri.yuzde(v.pil))
        Spacer(GlanceModifier.width(10.dp))
        Column(GlanceModifier.defaultWeight()) {
            Text(ad, maxLines = 1, style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 14.sp, fontWeight = FontWeight.Medium))
            Text(
                if (v.bagli) "$durum · ${WidgetVeri.yuzde(v.pil)}${if (v.sarj) t(" şarjda") else ""}" else durum, maxLines = 1,
                style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 12.sp),
            )
        }
    }
}

@Composable
private fun Orta(v: WidgetVeri, ad: String, durum: String, koyu: Boolean) {
    val ctx = LocalContext.current
    Column(GlanceModifier.fillMaxSize()) {
        Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(ad, maxLines = 1, modifier = GlanceModifier.defaultWeight(),
                style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 14.sp, fontWeight = FontWeight.Medium))
            Text(durum, maxLines = 1, style = TextStyle(color = if (v.bagli) GlanceTheme.colors.primary else GlanceTheme.colors.onSurfaceVariant, fontSize = 12.sp))
        }
        Spacer(GlanceModifier.height(8.dp))
        Row(GlanceModifier.fillMaxWidth().defaultWeight(), verticalAlignment = Alignment.CenterVertically, horizontalAlignment = Alignment.CenterHorizontally) {
            Gosterge("CPU", v.cpu, if (v.bagli) RENK_CPU else RENK_SONUK, koyu)
            Gosterge("RAM", v.ram, if (v.bagli) RENK_RAM else RENK_SONUK, koyu)
            Gosterge(if (v.sarj) t("Pil · şarjda") else t("Pil"), v.pil, if (v.bagli) RENK_PIL else RENK_SONUK, koyu)
        }
        Spacer(GlanceModifier.height(8.dp))
        Row(GlanceModifier.fillMaxWidth()) {
            Dugme(t("Mac'e gönder"), actionStartActivity(NabizWidget.anaIntent(ctx, 2)), GlanceModifier.defaultWeight())
            Spacer(GlanceModifier.width(8.dp))
            Dugme(t("Pano"), actionStartActivity(Intent(ctx, com.nabiz.android.kolay.PanoActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)), GlanceModifier.defaultWeight())
        }
    }
}

@Composable
private fun RowScope.Gosterge(etiket: String, deger: Int?, renk: Int, koyu: Boolean) {
    Column(GlanceModifier.defaultWeight(), horizontalAlignment = Alignment.CenterHorizontally) {
        Halka(deger, renk, koyu, 44, "$etiket ${WidgetVeri.yuzde(deger)}")
        Text(etiket, maxLines = 1, style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 11.sp))
    }
}

@Composable
private fun Halka(deger: Int?, renk: Int, koyu: Boolean, dp: Int, aciklama: String) {
    val ctx = LocalContext.current
    val px = (dp * ctx.resources.displayMetrics.density).toInt().coerceAtLeast(24)
    Box(GlanceModifier.size(dp.dp), contentAlignment = Alignment.Center) {
        Image(ImageProvider(halkaBitmap(deger, renk, if (koyu) 0x1FEEF3F4 else 0x1A0D1416, px)), contentDescription = aciklama, modifier = GlanceModifier.size(dp.dp))
        Text(deger?.toString() ?: "--", maxLines = 1, style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 11.sp, fontWeight = FontWeight.Medium))
    }
}

@Composable
private fun Dugme(metin: String, eylem: androidx.glance.action.Action, modifier: GlanceModifier) {
    Box(
        modifier.height(40.dp).background(GlanceTheme.colors.secondaryContainer).cornerRadius(20.dp).clickable(eylem),
        contentAlignment = Alignment.Center,
    ) {
        Text(metin, maxLines = 1, style = TextStyle(color = GlanceTheme.colors.onSecondaryContainer, fontSize = 13.sp, fontWeight = FontWeight.Medium))
    }
}

private val RENK_PIL = Color(0xFF3EA26B).toArgb()
private val RENK_CPU = Color(0xFF7CB7FF).toArgb()
private val RENK_RAM = Color(0xFFF6BC4E).toArgb()
private val RENK_SONUK = Color(0xFF808D94).toArgb()

/** Halka gosterge: iz + deger yayi (12 yonunden saat yonunde). Glance ozel cizim vermez; bitmap uretilir. */
private fun halkaBitmap(deger: Int?, renk: Int, iz: Int, px: Int): Bitmap {
    val bmp = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
    val c = Canvas(bmp)
    val sw = px * 0.12f
    val r = RectF(sw / 2, sw / 2, px - sw / 2, px - sw / 2)
    val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = sw; strokeCap = Paint.Cap.ROUND; color = iz }
    c.drawArc(r, 0f, 360f, false, p)
    if (deger != null && deger > 0) {
        p.color = renk
        c.drawArc(r, -90f, 360f * deger.coerceIn(0, 100) / 100f, false, p)
    }
    return bmp
}
