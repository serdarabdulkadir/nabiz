package com.nabiz.android.ui.kumanda

import com.nabiz.android.dil.t
import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.NabizApp
import com.nabiz.android.peer.Dalga3Message
import com.nabiz.android.peer.KumandaKlavye
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.ui.GlassSurface
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.PillAction
import com.nabiz.android.ui.PrimaryButton
import com.nabiz.android.ui.SectionLabel
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlin.math.max

// docs/protokol.md bolum 22.3: telefon = Mac kumandasi (touchpad, klavye, medya / sunum kisayollari).

/** Klavye alani her gonderimden sonra bu tampona doner; tampon silinince `sil` yollanir (bos alanda geri tusu da calissin). */
private const val TAMPON = "​​"

@Composable
fun KumandaScreen(onClose: () -> Unit) {
    val app = LocalContext.current.applicationContext as NabizApp
    val link by app.client.state.collectAsStateWithLifecycle()
    val izin by app.client.kumandaIzin.collectAsStateWithLifecycle()
    val bagli = link.phase == LinkPhase.READY
    // Mac kilitli ya da kumanda Mac'te kapaliyken olay yollanmaz (Mac de yok sayar).
    val engel = KumandaKurali.engel(bagli, izin, link.via, link.macState?.kilitli == true)
    val send: (PeerMessage) -> Unit = { m -> if (engel == null) app.client.hedef?.let { app.client.send(it, m) } }
    BackHandler(onBack = onClose)
    val c = MaterialTheme.nabiz

    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding().imePadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.sm),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.sm),
        ) {
            Text(
                t("Kapat"), style = NabizType.rowTitle, color = c.accent,
                modifier = Modifier.heightIn(min = 48.dp).pressable { onClose() }.semantics { role = Role.Button }.wrapContentHeight(),
            )
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(t("Kumanda"), style = NabizType.headline, color = c.text, modifier = Modifier.semantics { heading() })
                Text(
                    if (bagli) (link.macName ?: "Mac") else t("Mac'e bağlı değil"),
                    style = NabizType.caption, color = c.textSecondary, maxLines = 1,
                )
            }
            // Basligi ortalamak icin "Kapat" genisliginde bos alan.
            Box(Modifier.width(48.dp))
        }
        if (engel != null) {
            Bilgi(engel.baslik, engel.metin)
            return@Column
        }
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            val genis = maxWidth >= 600.dp || maxWidth > maxHeight
            val yanGenislik = if (maxWidth >= 840.dp) 340.dp else 280.dp
            if (genis) {
                // Yatay / genis ekran: solda genis touchpad, sagda kaydirilabilir kisayol sutunu.
                Row(Modifier.fillMaxSize().padding(Space.lg), horizontalArrangement = Arrangement.spacedBy(Space.lg)) {
                    Touchpad(send, Modifier.weight(1f).fillMaxHeight())
                    Column(
                        Modifier.width(yanGenislik).fillMaxHeight().verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(Space.sm),
                    ) { Kisayollar(send, dikey = true); Klavye(send) }
                }
            } else {
                Column(Modifier.fillMaxSize().padding(horizontal = Space.lg, vertical = Space.sm), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
                    Kisayollar(send, dikey = false)
                    Touchpad(send, Modifier.fillMaxWidth().weight(1f))
                    Klavye(send)
                }
            }
        }
    }
}

@Composable
private fun Bilgi(baslik: String, metin: String) {
    val c = MaterialTheme.nabiz
    GlassSurface(Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.xs), shape = NabizShapes.group) {
        Column(Modifier.fillMaxWidth().padding(Space.lg), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(baslik, style = NabizType.rowTitle, color = c.text)
            Text(metin, style = NabizType.caption, color = c.textSecondary)
        }
    }
}

/** Medya (oynat/duraklat, ses) ve sunum (onceki/sonraki slayt) kisayollari. */
@Composable
private fun Kisayollar(send: (PeerMessage) -> Unit, dikey: Boolean) {
    val view = LocalView.current
    val medya = listOf("degistir" to t("Oynat / Duraklat"), "ses-" to t("Ses −"), "ses+" to t("Ses +"))
    val sunum = listOf("sol" to t("Önceki slayt"), "sag" to t("Sonraki slayt"))
    fun tik() { view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP) }
    val ogeler: @Composable () -> Unit = {
        medya.forEach { (e, ad) -> PillAction(ad) { tik(); send(PeerMessage.MedyaKomut(e)) } }
        sunum.forEach { (t, ad) -> PillAction(ad) { tik(); send(KumandaKlavye(tus = t)) } }
    }
    if (dikey) {
        SectionLabel(t("Medya ve sunum"))
        FlowSatir { ogeler() }
    } else {
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(Space.xs)) { ogeler() }
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun FlowSatir(content: @Composable () -> Unit) {
    androidx.compose.foundation.layout.FlowRow(
        Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Space.xs), verticalArrangement = Arrangement.spacedBy(Space.xs),
    ) { content() }
}

/**
 * Touchpad: tek parmak tasir, dokun = sol tik, cift dokun = cift tik, iki parmak dokun = sag tik, iki parmak kaydirir,
 * uzun bas + surukle = surukleme. Deltalar birlestirilip en cok 60/sn yollanir.
 */
@Composable
private fun Touchpad(send: (PeerMessage) -> Unit, modifier: Modifier) {
    val c = MaterialTheme.nabiz
    val view = LocalView.current
    val sendNow by rememberUpdatedState(send)
    val birlestirici = remember { DeltaBirlestirici(60) }
    var surukluyor by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        while (true) withFrameMillis { t -> birlestirici.bosalt(t).forEach { sendNow(it) } }
    }
    fun jest(j: Jest) {
        val m: Dalga3Message = KumandaEsleme.mesaj(j)
        when (j) {
            Jest.SurukleBasla -> view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            is Jest.Dokun, Jest.CiftDokun, Jest.SurukleBitir -> view.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
            else -> {}
        }
        sendNow(m)
    }
    GlassSurface(
        modifier
            .semantics {
                contentDescription = t("Touchpad. Tek parmakla imleci taşı, dokun sol tık, iki parmakla dokun sağ tık, iki parmakla kaydır, uzun basıp sürükle.")
                customActions = listOf(
                    CustomAccessibilityAction(t("Sol tık")) { jest(Jest.Dokun(1)); true },
                    CustomAccessibilityAction(t("Sağ tık")) { jest(Jest.Dokun(2)); true },
                    CustomAccessibilityAction(t("Çift tık")) { jest(Jest.CiftDokun); true },
                )
            }
            .pointerInput(Unit) {
                var sonDokunus = 0L
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val t0 = down.uptimeMillis
                    var sonT = t0
                    var enCokParmak = 1
                    var yol = 0f
                    var uzun = false
                    var oncekiSayi = 1
                    while (true) {
                        val kalan = DokunusKurali.UZUN_BAS_MS - (sonT - t0)
                        val ev = if (!uzun && enCokParmak == 1 && yol <= DokunusKurali.DOKUN_MAKS_YOL && kalan > 0) {
                            withTimeoutOrNull(kalan) { awaitPointerEvent() }
                        } else awaitPointerEvent()
                        if (ev == null) {
                            // Parmak kipirdamadan uzun basildi: surukleme baslar.
                            uzun = true; surukluyor = true; sonT = t0 + DokunusKurali.UZUN_BAS_MS
                            jest(Jest.SurukleBasla)
                            continue
                        }
                        val basili = ev.changes.filter { it.pressed }
                        sonT = ev.changes.maxOf { it.uptimeMillis }
                        enCokParmak = max(enCokParmak, basili.size)
                        if (basili.isNotEmpty() && basili.size == oncekiSayi) {
                            val d = merkez(basili) { it.position } - merkez(basili) { it.previousPosition }
                            yol += d.getDistance()
                            val px = 1f / density
                            if (basili.size >= 2) birlestirici.kaydir(d.x * px, d.y * px)
                            else if (uzun || yol > DokunusKurali.DOKUN_MAKS_YOL) birlestirici.tasi(d.x * px, d.y * px)
                        }
                        oncekiSayi = basili.size
                        ev.changes.forEach { it.consume() }
                        if (basili.isEmpty()) break
                    }
                    if (uzun) { surukluyor = false; jest(Jest.SurukleBitir) }
                    else if (DokunusKurali.dokunusMu(sonT - t0, yol)) {
                        if (enCokParmak >= 2) jest(Jest.Dokun(if (enCokParmak >= 3) 3 else 2))
                        else if (t0 - sonDokunus <= DokunusKurali.CIFT_ARALIK_MS) { jest(Jest.CiftDokun); sonDokunus = 0L }
                        else { jest(Jest.Dokun(1)); sonDokunus = sonT }
                    }
                }
            },
        shape = NabizShapes.tile, contentAlignment = Alignment.Center,
    ) {
        Text(
            if (surukluyor) t("Sürükleniyor · bırakınca biter") else t("Taşımak için kaydır · dokun: tık · iki parmak: sağ tık ve kaydırma"),
            style = NabizType.caption, color = c.textTertiary, textAlign = TextAlign.Center,
            modifier = Modifier.padding(Space.xl),
        )
    }
}

private inline fun merkez(ps: List<PointerInputChange>, f: (PointerInputChange) -> Offset): Offset {
    var x = 0f; var y = 0f
    for (p in ps) { val o = f(p); x += o.x; y += o.y }
    return Offset(x / ps.size, y / ps.size)
}

/** Sistem klavyesi: yazilan anında `metin`, silme `sil`, yeni satir `enter`; ozel tuslar kapsul dugmelerle. */
@Composable
internal fun ColumnScope.Klavye(send: (PeerMessage) -> Unit) {
    val c = MaterialTheme.nabiz
    val view = LocalView.current
    val focus = remember { FocusRequester() }
    val kb = LocalSoftwareKeyboardController.current
    var alan by remember { mutableStateOf(TextFieldValue(TAMPON, TextRange(TAMPON.length))) }
    var acik by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(Space.xs)) {
        listOf("esc" to "Esc", "tab" to "Tab", "sol" to "←", "yukari" to "↑", "asagi" to "↓", "sag" to "→", "bosluk" to t("Boşluk")).forEach { (t, ad) ->
            PillAction(ad, Modifier.semantics { contentDescription = t("%1\$s tuşu", ad) }) {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); send(KumandaKlavye(tus = t))
            }
        }
    }
    if (acik) {
        GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
            BasicTextField(
                alan,
                onValueChange = { yeni ->
                    KumandaEsleme.metinFarki(alan.text, yeni.text).forEach { send(it) }
                    // Gonderilen metin alanda birikmez; tampon geri konur (bos alanda da geri tusu calisir).
                    alan = TextFieldValue(TAMPON, TextRange(TAMPON.length))
                },
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(Space.md).focusRequester(focus)
                    .semantics { contentDescription = t("Mac'e yaz: yazdıklarınız anında gider") },
                textStyle = NabizType.body.copy(color = c.text),
                cursorBrush = SolidColor(c.accent),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Text),
            )
        }
        Text(t("Yazdıklarınız anında Mac'e gider"), style = NabizType.caption, color = c.textSecondary)
        LaunchedEffect(Unit) { focus.requestFocus(); kb?.show() }
    }
    PrimaryButton(if (acik) t("Klavyeyi kapat") else t("Klavye"), Modifier.fillMaxWidth()) {
        if (acik) { kb?.hide(); acik = false } else acik = true
    }
}
