package com.nabiz.android.ui.kurulum

import com.nabiz.android.dil.t
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.peer.EslesMetin
import com.nabiz.android.peer.LinkPhase
import com.nabiz.android.peer.MacService
import com.nabiz.android.peer.QrEslesDurum
import com.nabiz.android.ui.BackgroundAccess
import com.nabiz.android.ui.GlassSurface
import com.nabiz.android.ui.MainViewModel
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.PrimaryButton
import com.nabiz.android.ui.SecondaryButton
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.reduceMotion
import com.nabiz.android.ui.theme.NabizMotion
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import kotlinx.coroutines.delay

/** Bolum 24.3 adimlari. Izinler toplu istenmez: her adim tek izin, gerekcesiyle. */
enum class KurulumAdim { HOSGELDIN, BAGLA, LISTE, PIL, OTOBASLAT, HAZIR }

fun xiaomiMi(): Boolean = Build.MANUFACTURER.lowercase().let { it.contains("xiaomi") || it.contains("redmi") || it.contains("poco") }

/**
 * Ilk acilis ya da pin yokken tam ekran kurulum; Ayarlar > Baglanti "Yeni Mac bagla (QR)" `BAGLA` adimindan acar.
 * `onBitti` kurulumu kapatir (Daha sonra / Basla).
 */
@Composable
fun KurulumScreen(vm: MainViewModel, baslangic: KurulumAdim = KurulumAdim.HOSGELDIN, onBitti: () -> Unit) {
    // Kurulum ekrandayken pinsiz otomatik baglanti / SAS yok; yalniz "Agdaki Mac'leri goster" (LISTE) adiminda acik.
    // Kurulum kapatilinca (Daha sonra / Basla) eski davranis geri gelir.
    val bitir: () -> Unit = { vm.pinsizOtomatik(true); onBitti() }
    val c = MaterialTheme.nabiz
    val ctx = LocalContext.current
    var adim by rememberSaveable { mutableStateOf(baslangic) }
    val link by vm.link.collectAsStateWithLifecycle()
    val pinned by vm.pinned.collectAsStateWithLifecycle()
    val qr by vm.qrDurum.collectAsStateWithLifecycle()
    val found by vm.found.collectAsStateWithLifecycle()
    var tarayici by rememberSaveable { mutableStateOf(false) }
    var qrHata by rememberSaveable { mutableStateOf<String?>(null) }
    var otoAcildi by rememberSaveable { mutableStateOf(false) }
    var resume by remember { mutableIntStateOf(0) }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val obs = LifecycleEventObserver { _, e -> if (e == Lifecycle.Event.ON_RESUME) resume++ }
        owner.lifecycle.addObserver(obs)
        onDispose { owner.lifecycle.removeObserver(obs) }
    }
    val pilOk = remember(resume, adim) { BackgroundAccess.batteryUnrestricted(ctx) }
    val bildirimOk = remember(resume, adim) {
        Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }
    val bagli = pinned != null && link.phase == LinkPhase.READY
    LaunchedEffect(adim) { vm.pinsizOtomatik(adim == KurulumAdim.LISTE) }

    fun pilSonrasi() = if (xiaomiMi()) KurulumAdim.OTOBASLAT else KurulumAdim.HAZIR
    fun baglandiSonrasi() = if (!pilOk) KurulumAdim.PIL else pilSonrasi()
    fun okut() {
        qrHata = null
        vm.qrSifirla()
        QrTarama.baslat(ctx, onKod = { kod -> qrHata = vm.qrOkundu(kod) }, onIptal = {}, onYedek = { tarayici = true })
    }

    // QR ya da listeden eslesme tamamlaninca kisa bir onay, sonra sonraki adim.
    LaunchedEffect(qr, bagli, adim) {
        if ((adim == KurulumAdim.BAGLA || adim == KurulumAdim.LISTE) && (qr is QrEslesDurum.Basarili || (adim == KurulumAdim.LISTE && bagli))) {
            delay(1_100)
            vm.qrSifirla()
            adim = baglandiSonrasi()
        }
    }
    // Pil muafiyeti verildi (sistem sayfasindan donus): kendiliginden ilerle.
    LaunchedEffect(pilOk, adim) { if (adim == KurulumAdim.PIL && pilOk) adim = pilSonrasi() }
    LaunchedEffect(resume) { if (adim == KurulumAdim.OTOBASLAT && otoAcildi) adim = KurulumAdim.HAZIR }

    BackHandler(enabled = !tarayici) {
        when (adim) {
            KurulumAdim.LISTE -> adim = KurulumAdim.BAGLA
            KurulumAdim.BAGLA -> if (baslangic == KurulumAdim.BAGLA) { vm.qrSifirla(); bitir() } else adim = KurulumAdim.HOSGELDIN
            else -> bitir()
        }
    }

    Box(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding()) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.sm), horizontalArrangement = Arrangement.End) {
                if (adim != KurulumAdim.HAZIR) {
                    Text(
                        if (baslangic == KurulumAdim.BAGLA && (adim == KurulumAdim.BAGLA || adim == KurulumAdim.LISTE)) t("Kapat") else t("Daha sonra"),
                        style = NabizType.rowTitle, color = c.accent,
                        modifier = Modifier.heightIn(min = 48.dp).pressable { vm.qrSifirla(); bitir() }.semantics { role = Role.Button }
                            .wrapContentHeight().padding(horizontal = Space.md),
                    )
                }
            }
            val reduced = reduceMotion()
            AnimatedContent(
                targetState = adim,
                transitionSpec = {
                    val t = if (reduced) NabizMotion.reduced<Float>() else NabizMotion.spring()
                    fadeIn(t) togetherWith fadeOut(t)
                },
                label = "kurulum",
                modifier = Modifier.weight(1f),
            ) { a ->
                Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), contentAlignment = Alignment.TopCenter) {
                    Column(
                        Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = Space.xl, vertical = Space.lg),
                        verticalArrangement = Arrangement.spacedBy(Space.lg),
                    ) {
                        when (a) {
                            KurulumAdim.HOSGELDIN -> {
                                Baslik(t("Nabız'a hoş geldin"), t("Mac'in ve telefonun durumu iki ekranda, canlı. Bağlamak bir QR okutmak kadar kolay."))
                                Spacer(Modifier.height(Space.xl))
                                PrimaryButton(t("Mac'i bağla"), Modifier.fillMaxWidth()) { adim = KurulumAdim.BAGLA }
                            }
                            KurulumAdim.BAGLA -> BaglaAdimi(qr, qrHata, onOkut = ::okut, onListe = { vm.qrSifirla(); qrHata = null; adim = KurulumAdim.LISTE })
                            KurulumAdim.LISTE -> ListeAdimi(found, bagli, link.phase, pinned?.id, onSec = vm::connectTo, onYenile = vm::rescan, onQr = { adim = KurulumAdim.BAGLA })
                            KurulumAdim.PIL -> {
                                Baslik(t("Arka planda bağlı kal"), t("Android pil tasarrufu için Nabız'ı durdurabilir. Muaf tutunca Mac kartı ve bildirimler kesilmez."))
                                PrimaryButton(t("Pil kısıtlamasından muaf tut"), Modifier.fillMaxWidth()) { BackgroundAccess.requestBattery(ctx) }
                                SecondaryButton(t("Şimdi değil"), Modifier.fillMaxWidth()) { adim = pilSonrasi() }
                            }
                            KurulumAdim.OTOBASLAT -> {
                                Baslik(t("Otomatik başlatma"), t("Xiaomi / HyperOS, izin verilmeyen uygulamaları yeniden başlatmaz. Açılan listede Nabız'ı açın, sonra geri dönün."))
                                PrimaryButton(t("Otomatik başlatmayı aç"), Modifier.fillMaxWidth()) { otoAcildi = true; BackgroundAccess.openAutostart(ctx) }
                                SecondaryButton(t("Atla"), Modifier.fillMaxWidth()) { adim = KurulumAdim.HAZIR }
                            }
                            KurulumAdim.HAZIR -> {
                                Baslik(t("Hazır"), if (pinned != null) t("Her şey yerinde. Eksik kalan varsa tek dokunuşla tamamlayabilirsin.") else t("Mac'i istediğin zaman Ayarlar › Bağlantı'dan bağlayabilirsin."))
                                GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
                                    Column(Modifier.fillMaxWidth()) {
                                        OzetSatiri("Mac", pinned?.name ?: t("Bağlı değil"), pinned != null) { adim = KurulumAdim.BAGLA }
                                        Ayrac()
                                        OzetSatiri(t("Arka planda çalışma"), if (pilOk) t("Açık") else t("Pil kısıtlaması açık"), pilOk) { BackgroundAccess.requestBattery(ctx) }
                                        if (xiaomiMi()) {
                                            Ayrac()
                                            OzetSatiri(t("Otomatik başlatma"), if (otoAcildi) t("Ayar sayfası açıldı") else t("Kapalı olabilir"), otoAcildi) { otoAcildi = true; BackgroundAccess.openAutostart(ctx) }
                                        }
                                        Ayrac()
                                        OzetSatiri(t("Bildirimler"), if (bildirimOk) t("Açık") else t("Kapalı: Mac kartı görünmez"), bildirimOk) { BackgroundAccess.openNotificationSettings(ctx) }
                                    }
                                }
                                PrimaryButton(t("Başla"), Modifier.fillMaxWidth()) { bitir() }
                            }
                        }
                    }
                }
            }
        }
        if (tarayici) ZxingTarayici(
            onKod = { kod -> tarayici = false; qrHata = vm.qrOkundu(kod) },
            onKapat = { tarayici = false },
        )
    }
}

@Composable
private fun Baslik(baslik: String, alt: String) {
    val c = MaterialTheme.nabiz
    Column(verticalArrangement = Arrangement.spacedBy(Space.sm)) {
        Text(baslik, style = NabizType.display, color = c.text, modifier = Modifier.semantics { heading() })
        Text(alt, style = NabizType.body, color = c.textSecondary)
    }
}

@Composable
private fun BaglaAdimi(qr: QrEslesDurum, okumaHatasi: String?, onOkut: () -> Unit, onListe: () -> Unit) {
    val c = MaterialTheme.nabiz
    Baslik(t("Mac'i bağla"), t("Mac'te menü çubuğundaki Nabız'ı açın; \"Telefonu bağla\" ekranındaki QR'ı okutun."))
    GlassSurface(Modifier.fillMaxWidth()) {
        Column(
            Modifier.fillMaxWidth().padding(Space.xl).semantics { liveRegion = LiveRegionMode.Polite },
            verticalArrangement = Arrangement.spacedBy(Space.md),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            when {
                qr is QrEslesDurum.Baglaniyor -> {
                    CircularProgressIndicator(color = c.accent, strokeWidth = 3.dp, modifier = Modifier.size(36.dp))
                    Text(t("%1\$s ile bağlanılıyor…", qr.ad), style = NabizType.headline, color = c.text, textAlign = TextAlign.Center)
                    Text(t("Kimlik doğrulanıyor, kod gerekmez."), style = NabizType.caption, color = c.textSecondary, textAlign = TextAlign.Center)
                }
                qr is QrEslesDurum.Basarili -> {
                    Box(Modifier.size(44.dp).background(c.accent, CircleShape), contentAlignment = Alignment.Center) {
                        Text("✓", style = NabizType.title, color = c.onAccent, modifier = Modifier.clearAndSetSemantics { })
                    }
                    Text(t("%1\$s bağlandı", qr.ad), style = NabizType.headline, color = c.text, textAlign = TextAlign.Center)
                }
                else -> {
                    val hata = okumaHatasi ?: (qr as? QrEslesDurum.Hata)?.let { EslesMetin.esles(it.neden) }
                    if (hata != null) Text(hata, style = NabizType.body, color = c.bad, textAlign = TextAlign.Center)
                    else Text(t("Telefon ile Mac aynı Wi‑Fi'da olmalı."), style = NabizType.body, color = c.textSecondary, textAlign = TextAlign.Center)
                    PrimaryButton(if (hata != null) t("Yeniden okut") else t("QR'ı okut"), Modifier.fillMaxWidth(), onClick = onOkut)
                }
            }
        }
    }
    if (qr !is QrEslesDurum.Baglaniyor && qr !is QrEslesDurum.Basarili) {
        Text(
            t("QR yok mu? Ağdaki Mac'leri göster"), style = NabizType.control, color = c.accent, textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).pressable(0.98f, onClick = onListe).semantics { role = Role.Button }.wrapContentHeight(),
        )
    }
}

@Composable
private fun ListeAdimi(found: List<MacService>, bagli: Boolean, phase: LinkPhase, pinnedId: String?, onSec: (String) -> Unit, onYenile: () -> Unit, onQr: () -> Unit) {
    val c = MaterialTheme.nabiz
    Baslik(t("Ağdaki Mac'ler"), t("Bir Mac seçin; iki ekranda aynı 6 haneli kod görünürse onaylayın."))
    GlassSurface(Modifier.fillMaxWidth(), shape = NabizShapes.group) {
        Column(Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }) {
            when {
                bagli -> Text(t("Bağlandı"), style = NabizType.rowTitle, color = c.text, modifier = Modifier.padding(Space.lg))
                phase == LinkPhase.CONNECTING || phase == LinkPhase.AWAIT_SAS ->
                    Row(Modifier.padding(Space.lg), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.md)) {
                        CircularProgressIndicator(color = c.accent, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
                        Text(if (phase == LinkPhase.AWAIT_SAS) t("Kodu onaylayın") else t("Bağlanılıyor…"), style = NabizType.rowTitle, color = c.text)
                    }
                found.isEmpty() -> Column(Modifier.padding(Space.lg), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.md)) {
                        CircularProgressIndicator(color = c.accent, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                        Text(t("Aranıyor…"), style = NabizType.rowTitle, color = c.text)
                    }
                    Text(t("Mac'te Nabız açık olmalı; telefon ve Mac aynı Wi‑Fi'da ya da Mac telefonun hotspot'unda."), style = NabizType.caption, color = c.textSecondary)
                }
                else -> found.forEachIndexed { i, m ->
                    val ok = pinnedId == null || pinnedId == m.id
                    if (i > 0) Ayrac()
                    Column(
                        Modifier.fillMaxWidth().heightIn(min = 52.dp).pressable(0.98f, ok) { onSec(m.id) }
                            .semantics(mergeDescendants = true) { role = Role.Button }.padding(horizontal = Space.lg, vertical = Space.md),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(m.name, style = NabizType.rowTitle, color = if (ok) c.text else c.textTertiary)
                        Text(if (ok) t("Bağlanmak için dokunun") else t("Başka bir Mac'le eşlisiniz"), style = NabizType.caption, color = c.textSecondary)
                    }
                }
            }
        }
    }
    SecondaryButton(t("Yeniden ara"), Modifier.fillMaxWidth(), onClick = onYenile)
    Text(
        t("QR ile bağla"), style = NabizType.control, color = c.accent, textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).pressable(0.98f, onClick = onQr).semantics { role = Role.Button }.wrapContentHeight(),
    )
}

@Composable
private fun OzetSatiri(baslik: String, alt: String, tamam: Boolean, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).pressable(0.98f, !tamam, onClick)
            .semantics(mergeDescendants = true) { if (!tamam) role = Role.Button }
            .padding(horizontal = Space.lg, vertical = Space.md),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Box(Modifier.size(24.dp).background(if (tamam) c.accent else c.warn, CircleShape), contentAlignment = Alignment.Center) {
            Text(if (tamam) "✓" else "!", style = NabizType.control, color = if (tamam) c.onAccent else c.bg, modifier = Modifier.clearAndSetSemantics { })
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(baslik, style = NabizType.rowTitle, color = c.text)
            Text(alt, style = NabizType.caption, color = if (tamam) c.textSecondary else c.warn)
        }
        if (!tamam) Text(t("Düzelt"), style = NabizType.control, color = c.accent)
    }
}

@Composable
private fun Ayrac() {
    Box(Modifier.fillMaxWidth().padding(start = Space.lg).height(1.dp).background(MaterialTheme.nabiz.separator))
}
