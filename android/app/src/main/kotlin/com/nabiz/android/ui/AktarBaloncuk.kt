package com.nabiz.android.ui

import com.nabiz.android.dil.Ceviri
import com.nabiz.android.dil.t
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.nabiz.android.NabizApp
import com.nabiz.android.R
import com.nabiz.android.aktar.AktarOpen
import com.nabiz.android.aktar.AktarService
import com.nabiz.android.aktar.AktarText
import com.nabiz.android.aktar.BaloncukOge
import com.nabiz.android.aktar.TransferInfo
import com.nabiz.android.aktar.TransferStatus
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlin.math.roundToInt

/** Glif adi -> simge ("telefon" / "iphone" / "smartphone" / "ipad" telefon simgesi, gerisi bilgisayar). */
fun baloncukIcon(glif: String): Int = when (glif) {
    "telefon", "iphone", "smartphone", "ipad" -> R.drawable.ic_aktar_telefon
    else -> R.drawable.ic_aktar_mac
}

/** Overlay ve uygulama ici baloncuk icin ortak baglanti: eylemleri uygulamaya baglar. */
@Composable
fun BaloncukKatman(ogeler: List<BaloncukOge>, modifier: Modifier = Modifier) {
    val app = LocalContext.current.applicationContext as NabizApp
    BaloncukYigin(
        ogeler, modifier,
        onKabul = { aid -> AktarService.ensureRunning(app); app.aktar.accept(aid) },
        onReddet = { aid -> app.aktar.reject(aid) },
        onIzin = { cid, ok -> app.bulutOda.izin(cid, ok) },
        onAc = { t -> AktarOpen.open(app, t) },
        onGizle = { app.baloncuk.gizle(it) },
    )
}

/** Ekranin ustunde yigilan cam kartlar (en cok 3). */
@Composable
fun BaloncukYigin(
    ogeler: List<BaloncukOge>, modifier: Modifier = Modifier,
    onKabul: (String) -> Unit, onReddet: (String) -> Unit, onIzin: (String, Boolean) -> Unit,
    onAc: (TransferInfo) -> Unit, onGizle: (String) -> Unit,
) {
    Column(modifier.fillMaxWidth().padding(horizontal = Space.sm, vertical = Space.xs), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
        ogeler.forEach { o ->
            androidx.compose.runtime.key(o.anahtar) { BaloncukKart(o, onKabul, onReddet, onIzin, onAc) { onGizle(o.anahtar) } }
        }
    }
}

/** Tek cam kart: kaynak glifi + ad, ozet, onay gerekiyorsa esit boy Reddet / Kabul et, suren aktarimda halka + yuzde + hiz, bitince "Bitti" + Aç. */
@Composable
fun BaloncukKart(
    oge: BaloncukOge, onKabul: (String) -> Unit, onReddet: (String) -> Unit, onIzin: (String, Boolean) -> Unit,
    onAc: (TransferInfo) -> Unit, onGizle: () -> Unit,
) {
    var drag by remember { mutableFloatStateOf(0f) }
    var boy by remember { mutableFloatStateOf(0f) }
    GlassSurface(
        Modifier.fillMaxWidth()
            .offset { IntOffset(0, drag.roundToInt()) }
            .onSizeChanged { boy = it.height.toFloat() }
            .pointerInput(Unit) {
                // Yukari kaydirinca gizlenir (kayit listede kalir).
                detectVerticalDragGestures(
                    onDragEnd = { if (drag < -boy * 0.35f) onGizle() else drag = 0f },
                    onDragCancel = { drag = 0f },
                ) { _, d -> drag = (drag + d).coerceAtMost(0f) }
            },
        shape = NabizShapes.tile,
    ) {
        Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(Space.md)) {
            when (oge) {
                is BaloncukOge.WebIzin -> {
                    BaslikSatiri(oge.istek.ad, t("Bu tarayıcıya izin ver?"), baloncukIcon(oge.istek.glif), null, null)
                    EylemSatiri(t("Reddet"), t("İzin ver"), { onIzin(oge.istek.cid, false) }) { onIzin(oge.istek.cid, true) }
                }
                is BaloncukOge.Aktarim -> {
                    val t = oge.t
                    val bekliyor = t.status == TransferStatus.WAITING || t.status == TransferStatus.CONNECTING
                    val ilerleme = if (t.status == TransferStatus.ACTIVE) t.percent / 100f else null
                    val alt = when (t.status) {
                        TransferStatus.ACTIVE -> Ceviri.yuzde(t.percent) + (if (t.speedBps > 0) " · " + Format.rate(t.speedBps) else "") + " · " + AktarText.ozet(t.files)
                        TransferStatus.CONNECTING -> t("Bağlanıyor · ") + AktarText.ozet(t.files)
                        else -> AktarText.ozet(t.files)
                    }
                    BaslikSatiri(t.peer, alt, baloncukIcon(t.glif), ilerleme, if (t.status == TransferStatus.DONE) t else null, onAc, bekliyor)
                    if (t.status == TransferStatus.OFFERED) EylemSatiri(t("Reddet"), t("Kabul et"), { onReddet(t.aid) }) { onKabul(t.aid) }
                }
            }
        }
    }
}

@Composable
private fun BaslikSatiri(
    ad: String, alt: String, icon: Int, ilerleme: Float?, biten: TransferInfo?, onAc: (TransferInfo) -> Unit = {}, bekliyor: Boolean = false,
) {
    val c = MaterialTheme.nabiz
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.md), verticalAlignment = Alignment.CenterVertically) {
        MacAvatar(52, ilerleme, icon = icon, bekliyor = bekliyor)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(ad, style = NabizType.headline, color = c.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (biten != null) {
                Text("✓ Bitti · " + AktarText.ozet(biten.files), style = NabizType.caption, color = c.good, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } else {
                Text(alt, style = NabizType.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (biten != null && biten.locations.isNotEmpty()) {
            PillAction(t("Aç")) { onAc(biten) }
        }
    }
}

/** Esit boy ve genislikte iki dugme: ikincil (Reddet) + birincil (Kabul et / İzin ver). */
@Composable
private fun EylemSatiri(ret: String, kabul: String, onRet: () -> Unit, onKabul: () -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
        SecondaryButton(ret, Modifier.weight(1f), onClick = onRet)
        PrimaryButton(kabul, Modifier.weight(1f), onClick = onKabul)
    }
}
