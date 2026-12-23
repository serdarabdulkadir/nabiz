package com.nabiz.android.ui.mac

import com.nabiz.android.dil.t
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nabiz.android.NabizApp
import com.nabiz.android.dosya.MacDosyaMantik
import com.nabiz.android.peer.DosyaOge
import com.nabiz.android.ui.NabizShapes
import com.nabiz.android.ui.PillAction
import com.nabiz.android.ui.PrimaryButton
import com.nabiz.android.ui.SecondaryButton
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.Space
import com.nabiz.android.ui.theme.nabiz
import com.nabiz.android.ui.Format

// docs/protokol.md bolum 23.2: Mac'in dosyalari (liste/izgara, yol cubugu, suzme, coklu secim + Telefona indir).

@Composable
fun MacDosyaScreen(onClose: () -> Unit) {
    val app = LocalContext.current.applicationContext as NabizApp
    val vm: MacDosyaVM = viewModel { MacDosyaVM(app) }
    val d by vm.durum.collectAsStateWithLifecycle()
    val secili by vm.secili.collectAsStateWithLifecycle()
    val surum by vm.kucukSurum.collectAsStateWithLifecycle()
    val link by app.client.state.collectAsStateWithLifecycle()
    var izgara by rememberSaveable { mutableStateOf(false) }
    var sorgu by rememberSaveable(d.yol) { mutableStateOf("") }
    var siralama by rememberSaveable { mutableStateOf(MacDosyaMantik.Siralama.AD) }
    var not by remember { mutableStateOf<String?>(null) }
    var onizlenen by rememberSaveable(d.yol) { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { vm.baslat() }
    BackHandler {
        when {
            secili.isNotEmpty() -> vm.secimiKaldir()
            d.yol.isNotEmpty() -> vm.ac(MacDosyaMantik.ust(d.yol) ?: "")
            else -> onClose()
        }
    }
    val c = MaterialTheme.nabiz
    val gorunen = remember(d.ogeler, sorgu, siralama) { MacDosyaMantik.sirala(MacDosyaMantik.suz(d.ogeler, sorgu), siralama) }
    val kok = link.macName ?: "Mac"

    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding().imePadding()) {
        MacUstBar(t("Mac'in dosyaları"), if (secili.isNotEmpty()) t("%1\$s öğe seçili", secili.size) else kok, onClose) {
            PillAction(if (izgara) t("Liste") else t("Izgara"), Modifier.semantics { contentDescription = if (izgara) t("Liste görünümü") else t("Izgara görünümü") }) { izgara = !izgara }
        }
        // Yol cubugu: her parca dokunulabilir.
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = Space.lg), verticalAlignment = Alignment.CenterVertically) {
            MacDosyaMantik.yolCubugu(d.yol, kok).forEachIndexed { i, (ad, yol) ->
                if (i > 0) Text("›", style = NabizType.body, color = c.textTertiary, modifier = Modifier.padding(horizontal = Space.xs))
                val son = yol == d.yol
                Text(
                    ad, style = NabizType.control, color = if (son) c.text else c.accent, maxLines = 1,
                    modifier = Modifier.heightIn(min = 48.dp).pressable(enabled = !son) { vm.ac(yol) }.semantics { role = Role.Button }
                        .padding(horizontal = Space.xs, vertical = Space.md),
                )
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = Space.lg), horizontalArrangement = Arrangement.spacedBy(Space.sm), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = sorgu, onValueChange = { sorgu = it }, singleLine = true, modifier = Modifier.weight(1f),
                placeholder = { Text(t("Bu klasörde ara"), maxLines = 1) },
                shape = NabizShapes.control, textStyle = NabizType.body.copy(color = c.text),
                colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = c.accent, unfocusedBorderColor = c.separator, cursorColor = c.accent),
            )
            val sAd = when (siralama) { MacDosyaMantik.Siralama.AD -> t("Ad"); MacDosyaMantik.Siralama.TARIH -> t("Tarih"); MacDosyaMantik.Siralama.BOYUT -> t("Boyut") }
            PillAction(sAd, Modifier.semantics { contentDescription = t("Sıralama: %1\$s. Değiştirmek için dokunun", sAd) }) {
                siralama = MacDosyaMantik.Siralama.entries[(siralama.ordinal + 1) % MacDosyaMantik.Siralama.entries.size]
            }
        }
        // Yukleme cubugu icin yer hep ayrili: gelip gidince liste zıplamaz.
        Box(Modifier.fillMaxWidth().padding(horizontal = Space.lg, vertical = Space.xs).height(4.dp)) {
            androidx.compose.animation.AnimatedVisibility(d.yukleniyor, enter = androidx.compose.animation.fadeIn(), exit = androidx.compose.animation.fadeOut()) {
                LinearProgressIndicator(Modifier.fillMaxWidth(), color = c.accent, trackColor = c.track)
            }
        }

        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            val ikiSutun = maxWidth >= 600.dp
            val agacGenislik = if (maxWidth >= 840.dp) 300.dp else 240.dp
            Row(Modifier.fillMaxSize()) {
                if (ikiSutun) {
                    Agac(d, kok, gorunen.filter { it.klasor }, Modifier.width(agacGenislik).fillMaxHeight()) { vm.ac(it) }
                }
                Box(Modifier.weight(1f).fillMaxHeight()) {
                    val hata = d.hata
                    when {
                        hata != null -> { val (b, m) = macHata(hata, t("Telefondan Mac dosyalarına erişim")); MacDurumKarti(b, m, { vm.yenile() }) }
                        !d.yukleniyor && d.ogeler.isEmpty() -> MacDurumKarti(t("Klasör boş"), t("Bu klasörde gösterilecek öğe yok."))
                        !d.yukleniyor && gorunen.isEmpty() -> MacDurumKarti(t("Eşleşme yok"), t("\"%1\$s\" adında öğe bu klasörde yok.", sorgu))
                        d.yukleniyor && d.ogeler.isEmpty() -> IskeletListe()
                        else -> Icerik(gorunen, d.yol, izgara, secili, vm, surum, d.kesildi) { onizlenen = it.ad }
                    }
                }
            }
        }
        androidx.compose.animation.AnimatedVisibility(not != null) {
            Text(not ?: "", style = NabizType.caption, color = c.textSecondary, modifier = Modifier.padding(horizontal = Space.lg, vertical = Space.xs))
        }
        androidx.compose.animation.AnimatedVisibility(secili.isNotEmpty()) {
            Row(Modifier.fillMaxWidth().padding(Space.lg), horizontalArrangement = Arrangement.spacedBy(Space.sm)) {
                SecondaryButton(t("Seçimi kaldır"), Modifier.weight(1f)) { vm.secimiKaldir() }
                PrimaryButton(t("Telefona indir"), Modifier.weight(1f)) {
                    not = if (vm.indir()) t("İndirme başladı. İlerleme Aktar sekmesinde.") else t("Mac'e bağlı değil")
                }
            }
        }
    }
    // Spesifikasyon B: dosyaya dokununca tam boy onizleme (klasordeki dosyalar arasinda saga-sola gecis).
    onizlenen?.let { ad ->
        val dosyalar = gorunen.filter { !it.klasor }
        MacDosyaOnizleyici(dosyalar, dosyalar.indexOfFirst { it.ad == ad }.coerceAtLeast(0), d.yol, vm) { onizlenen = null }
    }
}

/** Ilk yukleme iskeleti: Satir ile ayni yukseklikte (56 dp) yer tutucular; icerik gelince yerlesim oynamaz. */
@Composable
private fun IskeletListe() {
    val c = MaterialTheme.nabiz
    Column(Modifier.fillMaxSize().padding(vertical = Space.sm).semantics { contentDescription = t("Yükleniyor") }) {
        repeat(8) { i ->
            Row(
                Modifier.fillMaxWidth().height(56.dp).padding(horizontal = Space.lg, vertical = Space.sm),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.md),
            ) {
                Box(Modifier.size(40.dp).background(c.fill, NabizShapes.row))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
                    Box(Modifier.fillMaxWidth(if (i % 2 == 0) 0.6f else 0.45f).height(12.dp).background(c.fill, CircleShape))
                    Box(Modifier.fillMaxWidth(0.3f).height(10.dp).background(c.fill, CircleShape))
                }
            }
        }
    }
}

@Composable
private fun Agac(d: MacDosyaVM.Durum, kok: String, altKlasorler: List<DosyaOge>, modifier: Modifier, onAc: (String) -> Unit) {
    val c = MaterialTheme.nabiz
    val zincir = MacDosyaMantik.yolCubugu(d.yol, kok)
    LazyColumn(modifier.background(c.card).padding(vertical = Space.sm)) {
        items(zincir.size, key = { "z/" + zincir[it].second }) { i ->
            val (ad, yol) = zincir[i]
            AgacSatir(ad, i, yol == d.yol) { onAc(yol) }
        }
        items(altKlasorler, key = { "k/" + it.ad }) { o -> AgacSatir(o.ad, zincir.size, false) { onAc(MacDosyaMantik.birlestir(d.yol, o.ad)) } }
    }
}

@Composable
private fun AgacSatir(ad: String, derinlik: Int, secili: Boolean, onClick: () -> Unit) {
    val c = MaterialTheme.nabiz
    Text(
        ad, style = NabizType.control, color = if (secili) c.accent else c.text, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).pressable { onClick() }
            .semantics { role = Role.Button; selected = secili }
            .padding(start = Space.lg + (derinlik.coerceAtMost(6) * 12).dp, end = Space.md, top = Space.md, bottom = Space.md),
    )
}

@Composable
private fun Icerik(ogeler: List<DosyaOge>, yol: String, izgara: Boolean, secili: Set<String>, vm: MacDosyaVM, surum: Int, kesildi: Boolean, onOnizle: (DosyaOge) -> Unit) {
    val tik: (DosyaOge) -> Unit = { o ->
        when {
            o.klasor && secili.isEmpty() -> vm.ac(MacDosyaMantik.birlestir(yol, o.ad))
            !o.klasor && secili.isEmpty() -> onOnizle(o)
            else -> vm.secimDegistir(o)
        }
    }
    val uzun: (DosyaOge) -> Unit = { vm.secimDegistir(it) }
    if (izgara) {
        LazyVerticalGrid(GridCells.Adaptive(112.dp), Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(Space.lg),
            horizontalArrangement = Arrangement.spacedBy(Space.sm), verticalArrangement = Arrangement.spacedBy(Space.sm)) {
            items(ogeler, key = { it.ad }) { o ->
                LaunchedEffect(o.ad) { vm.kucukIste(o) }
                Kart(o, MacDosyaMantik.birlestir(yol, o.ad) in secili, vm, yol, surum, tik, uzun)
            }
        }
    } else {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(vertical = Space.sm)) {
            items(ogeler, key = { it.ad }) { o ->
                LaunchedEffect(o.ad) { vm.kucukIste(o) }
                Satir(o, MacDosyaMantik.birlestir(yol, o.ad) in secili, vm, yol, surum, tik, uzun)
            }
            if (kesildi) item(key = "kesildi") { Text(t("İlk %1\$s öğe gösteriliyor. Aramayla daraltın.", MacDosyaMantik.EN_COK_OGE), style = NabizType.caption, color = MaterialTheme.nabiz.textSecondary, modifier = Modifier.padding(Space.lg)) }
        }
    }
}

private fun tarih(sn: Long): String? = if (sn <= 0) null else
    java.text.SimpleDateFormat("d MMM yyyy HH:mm", com.nabiz.android.dil.Ceviri.yerel).format(java.util.Date(sn * 1000))

private fun altSatir(o: DosyaOge): String = if (o.klasor) t("Klasör") else listOfNotNull(o.boyut?.let { Format.bytes(it) }, tarih(o.degisme)).joinToString(" · ")

@Composable
private fun Simge(o: DosyaOge, vm: MacDosyaVM, yol: String, @Suppress("UNUSED_PARAMETER") surum: Int, modifier: Modifier) {
    val c = MaterialTheme.nabiz
    val bmp = vm.onbellek.al(MacDosyaMantik.birlestir(yol, o.ad))
    Box(modifier.clip(NabizShapes.control).background(if (o.klasor) c.accentSoft else c.fill), contentAlignment = Alignment.Center) {
        if (bmp != null) Image(bmp, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Text(if (o.klasor) "▤" else (o.ad.substringAfterLast('.', "").take(4).uppercase().ifEmpty { "•" }), style = NabizType.micro, color = if (o.klasor) c.accent else c.textSecondary, maxLines = 1)
    }
}

@Composable
private fun Satir(o: DosyaOge, sec: Boolean, vm: MacDosyaVM, yol: String, surum: Int, tik: (DosyaOge) -> Unit, uzun: (DosyaOge) -> Unit) {
    val c = MaterialTheme.nabiz
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).background(if (sec) c.accentSoft else androidx.compose.ui.graphics.Color.Transparent)
            .combinedClickable(onClick = { tik(o) }, onLongClick = { uzun(o) })
            .semantics { selected = sec; contentDescription = "${o.ad}, ${altSatir(o)}${if (sec) t(", seçili") else ""}" }
            .padding(horizontal = Space.lg, vertical = Space.sm),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.md),
    ) {
        Simge(o, vm, yol, surum, Modifier.size(44.dp))
        Column(Modifier.weight(1f)) {
            Text(o.ad, style = NabizType.rowTitle, color = c.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(altSatir(o), style = NabizType.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (sec) Text("✓", style = NabizType.headline, color = c.accent)
    }
}

@Composable
private fun Kart(o: DosyaOge, sec: Boolean, vm: MacDosyaVM, yol: String, surum: Int, tik: (DosyaOge) -> Unit, uzun: (DosyaOge) -> Unit) {
    val c = MaterialTheme.nabiz
    Column(
        Modifier.clip(NabizShapes.tile).background(if (sec) c.accentSoft else c.card)
            .combinedClickable(onClick = { tik(o) }, onLongClick = { uzun(o) })
            .semantics { selected = sec; contentDescription = "${o.ad}, ${altSatir(o)}${if (sec) t(", seçili") else ""}" }
            .padding(Space.sm),
        verticalArrangement = Arrangement.spacedBy(Space.xs),
    ) {
        Simge(o, vm, yol, surum, Modifier.fillMaxWidth().aspectRatio(1f))
        Text(o.ad, style = NabizType.caption, color = c.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}
