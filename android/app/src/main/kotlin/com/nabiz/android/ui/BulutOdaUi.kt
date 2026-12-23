package com.nabiz.android.ui

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.t
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nabiz.android.bulut.BulutOdaDurum
import com.nabiz.android.bulut.BulutOdaFaz
import com.nabiz.android.bulut.BulutOdaIzin
import com.nabiz.android.bulut.QrKod
import com.nabiz.android.bulut.WebIstemci
import com.nabiz.android.ui.theme.NabizShape
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/**
 * Eski ana gorunum karti: Aktar sadelestirmesiyle icerik "+ Cihaz ekle" sayfasina (BulutOdaPanel) tasindi; izin istekleri
 * ve bagli tarayicilar AktarTab'da. NabizRoot cagrisi geriye donuk uyum icin duruyor, hicbir sey cizmez.
 */
@Suppress("UNUSED_PARAMETER")
@Composable
fun BulutOdaCard(
    durum: BulutOdaDurum, onBaslat: () -> Unit, onDurdur: () -> Unit,
    onIzin: (String, Boolean) -> Unit, onUnut: (String) -> Unit, onSun: (String) -> Unit,
) = Unit

/** "Tarayicidan baglan" (bolum 16): uygulamasi olmayan cihaz QR ile telefona baglanir; her tarayici izin ister. Cihaz ekle sayfasinda. */
@Composable
fun BulutOdaPanel(
    durum: BulutOdaDurum, onBaslat: () -> Unit, onDurdur: () -> Unit,
    onIzin: (String, Boolean) -> Unit, onUnut: (String) -> Unit, onSun: (String) -> Unit,
) {
    val c = MaterialTheme.nabiz
    GlassSurface(Modifier.fillMaxWidth()) { Column(
        Modifier.fillMaxWidth().padding(Space.xl),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        if (durum.faz == BulutOdaFaz.KAPALI) {
            Text(
                t("Uygulaması olmayan cihaz (iPhone, Windows, Linux) QR'ı okutup telefonla dosya alışverişi yapar. Uçtan uca şifreli; Cloudflare içeriği göremez."),
                style = NabizType.body, color = c.textSecondary, textAlign = TextAlign.Center,
            )
            // Aktar ekraninda birincil dugme "Mac'e gonder"; bu ikincil.
            SecondaryButton(t("QR kodu göster"), Modifier.padding(top = Space.sm).fillMaxWidth()) { onBaslat() }
            return@Column
        }
        val adres = durum.adres.orEmpty()
        if (adres.isNotEmpty()) QrGorunum(adres)
        val clip = LocalClipboardManager.current
        Text(
            if (durum.faz == BulutOdaFaz.HAZIR) t("Hazır · cihazın kamerasıyla okut ya da adrese dokunup kopyala") else t("Bağlanıyor…"),
            style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center,
        )
        Text(
            adres, style = NabizType.caption, color = c.accent, textAlign = TextAlign.Center, maxLines = 2,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
            modifier = Modifier.background(c.fill, NabizShapes.control).pressable { clip.setText(AnnotatedString(adres)) }.padding(horizontal = Space.md, vertical = Space.sm),
        )
        durum.istemciler.forEach { IstemciSatir(it, onIzin, onUnut, onSun) }
        SecondaryButton(t("Bağlantıyı kes"), Modifier.padding(top = Space.xs).fillMaxWidth()) { onDurdur() }
    } }
}

@Composable
private fun QrGorunum(metin: String) {
    val m = remember(metin) { QrKod.uret(metin) }
    val quiet = 2
    Box(Modifier.size(200.dp).background(Color.White, NabizShapes.card).padding(12.dp)) {
        Canvas(Modifier.size(184.dp)) {
            val n = m.boyut + quiet * 2
            val cell = size.width / n
            for (y in 0 until m.boyut) for (x in 0 until m.boyut) {
                if (m[x, y]) drawRect(Color.Black, Offset((x + quiet) * cell, (y + quiet) * cell), Size(cell + 0.5f, cell + 0.5f))
            }
        }
    }
}

@Composable
private fun IstemciSatir(i: WebIstemci, onIzin: (String, Boolean) -> Unit, onUnut: (String) -> Unit, onSun: (String) -> Unit) {
    val c = MaterialTheme.nabiz
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(i.ad, style = NabizType.rowTitle, color = c.text, maxLines = 1)
            Text(
                when {
                    i.izin == BulutOdaIzin.BEKLIYOR -> t("İzin bekliyor")
                    i.izin == BulutOdaIzin.REDDEDILDI -> t("Reddedildi")
                    i.bagli -> t("Bağlı") + if (i.sunulan > 0) " · " + t("%1\$s sunuldu", Ceviri.dosya(i.sunulan)) else ""
                    else -> t("Bağlı değil")
                },
                style = NabizType.caption, color = c.textSecondary,
            )
        }
        when {
            i.izin == BulutOdaIzin.BEKLIYOR -> Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                Text(t("Reddet"), style = NabizType.rowTitle, color = c.textSecondary, modifier = Modifier.pressable { onIzin(i.cid, false) }.padding(Space.sm))
                Text(t("İzin ver"), style = NabizType.rowTitle, color = c.text, modifier = Modifier.pressable { onIzin(i.cid, true) }.padding(Space.sm))
            }
            else -> Row(horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                if (i.izin == BulutOdaIzin.IZINLI && i.bagli)
                    Text(t("Dosya gönder"), style = NabizType.rowTitle, color = c.accent, modifier = Modifier.pressable { onSun(i.cid) }.padding(Space.sm))
                // Izin verilen / reddedilen tarayici unutulur: bagliysa kapanir, tekrar gelirse izin yeniden sorulur.
                Text(t("Unut"), style = NabizType.rowTitle, color = c.textSecondary, modifier = Modifier.pressable { onUnut(i.cid) }.padding(Space.sm))
            }
        }
    }
}
