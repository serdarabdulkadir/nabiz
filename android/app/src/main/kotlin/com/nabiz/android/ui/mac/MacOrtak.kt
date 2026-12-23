package com.nabiz.android.ui.mac

import com.nabiz.android.dil.t
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.nabiz.android.ui.GlassSurface
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.SecondaryButton
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz

/** Bolum 23 ekranlarinin ortak hata metinleri: (baslik, aciklama). `ozellik`: Mac ayarinin adi. */
internal fun macHata(kod: String, ozellik: String): Pair<String, String> = when (kod) {
    "izin_yok" -> t("Mac'te kapalı") to t("Mac'te Nabız > Ayarlar > Telefon'da \"%1\$s\" ayarını açın. İzin istenirse Mac'te onaylayın.", ozellik)
    "yol_gecersiz" -> t("Bu klasör açılamıyor") to t("Klasör taşınmış, silinmiş ya da erişime kapalı olabilir.")
    "bilinmeyen_tip" -> t("Mac'teki Nabız eski") to t("Bu özellik için Mac'teki Nabız'ı güncelleyin.")
    "mesgul" -> t("Mac meşgul") to t("Biraz sonra yeniden deneyin.")
    "cok_buyuk" -> t("Görüntü çok büyük") to t("Mac görüntüyü gönderemedi. Yeniden deneyin.")
    "zaman_asimi" -> t("Mac yanıt vermedi") to t("Bağlantı yavaş olabilir. Yeniden deneyin.")
    "bagli_degil" -> t("Mac'e bağlı değil") to t("Mac'te Nabız açık ve aynı ağda ya da uzak odada olmalı.")
    else -> t("Bir sorun oldu") to t("Yeniden deneyin.")
}

/** Ust cubuk: solda Kapat (48 dp), ortada baslik + alt satir, sagda isteğe bagli eylemler. */
@Composable
internal fun MacUstBar(baslik: String, alt: String?, onClose: () -> Unit, eylemler: @Composable RowScope.() -> Unit = {}) {
    val c = MaterialTheme.nabiz
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.sm),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.sm),
    ) {
        Text(
            t("Kapat"), style = NabizType.rowTitle, color = c.accent, maxLines = 1,
            modifier = Modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).pressable { onClose() }.semantics { role = Role.Button }.wrapContentHeight(),
        )
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(baslik, style = NabizType.headline, color = c.text, maxLines = 1, modifier = Modifier.semantics { heading() })
            if (alt != null) Text(alt, style = NabizType.caption, color = c.textSecondary, maxLines = 1)
        }
        Row(Modifier.widthIn(min = 48.dp), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically, content = eylemler)
    }
}

/** Bos / hata / izin yok durumu karti; `yeniden` verilirse tek eylem dugmesi. */
@Composable
internal fun MacDurumKarti(baslik: String, metin: String, yeniden: (() -> Unit)? = null, modifier: Modifier = Modifier) {
    val c = MaterialTheme.nabiz
    Box(modifier.fillMaxWidth().padding(Space.lg), contentAlignment = Alignment.TopCenter) {
        GlassSurface(Modifier.fillMaxWidth().widthIn(max = 560.dp), shape = NabizShapes.group) {
            Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                Text(baslik, style = NabizType.rowTitle, color = c.text)
                Text(metin, style = NabizType.caption, color = c.textSecondary)
                if (yeniden != null) SecondaryButton(t("Yeniden dene"), Modifier.fillMaxWidth()) { yeniden() }
            }
        }
    }
}
