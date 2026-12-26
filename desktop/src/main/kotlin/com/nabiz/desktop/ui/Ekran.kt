package com.nabiz.desktop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nabiz.android.peer.Snapshot
import com.nabiz.desktop.AktarDurum
import com.nabiz.desktop.AktarYon
import com.nabiz.desktop.Baglanti
import com.nabiz.desktop.Metin
import com.nabiz.desktop.NabizUygulama
import com.nabiz.desktop.Bicim

private val Yuvarlak = RoundedCornerShape(18.dp)

@Composable
fun AnaEkran(app: NabizUygulama, onPickFiles: () -> Unit) {
    val r = LocalRenk.current
    var sekme by remember { mutableStateOf(0) }
    val kanal by app.sunucu.state.collectAsState()
    Column(Modifier.fillMaxSize().background(r.bg).padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(Metin.UYGULAMA, style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.weight(1f))
            Durum(kanal.baglanti == Baglanti.BAGLI, if (kanal.baglanti == Baglanti.BAGLI) "${Metin.BAGLI} · ${kanal.telefonAdi ?: ""}" else Metin.BEKLIYOR)
        }
        Spacer(Modifier.height(12.dp))
        HapSecici(listOf(Metin.SEKME_BU, Metin.SEKME_TELEFON, Metin.SEKME_AKTAR, Metin.SEKME_AYARLAR), sekme) { sekme = it }
        Spacer(Modifier.height(12.dp))
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when (sekme) {
                0 -> { val s by app.sunucu.own.collectAsState(); SnapshotKarolari(s, kendi = true) }
                1 -> TelefonSekmesi(app)
                2 -> AktarSekmesi(app, onPickFiles)
                else -> AyarlarSekmesi(app)
            }
        }
    }
    val sas = kanal.sas
    if (sas != null) {
        AlertDialog(
            onDismissRequest = {},
            title = { Text(Metin.ESLESME_BASLIK) },
            text = {
                Column {
                    Text(Metin.ESLESME_ACIKLAMA)
                    if (kanal.sasAd.isNotBlank()) Text(kanal.sasAd, style = MaterialTheme.typography.bodySmall)
                    Spacer(Modifier.height(12.dp))
                    Text(sas.chunked(3).joinToString(" "), fontSize = 36.sp, fontWeight = FontWeight.Bold, color = r.acc)
                }
            },
            confirmButton = { Button(onClick = { app.sunucu.confirmSas(true) }) { Text(Metin.ONAYLA) } },
            dismissButton = { TextButton(onClick = { app.sunucu.confirmSas(false) }) { Text(Metin.REDDET) } },
        )
    }
    val bekleyen by app.aktar.bekleyen.collectAsState()
    bekleyen.firstOrNull()?.let { t ->
        AlertDialog(
            onDismissRequest = {},
            title = { Text(Metin.AKTAR_GELEN) },
            text = {
                Column {
                    Text(Metin.aktarTeklif(kanal.telefonAdi ?: Metin.SEKME_TELEFON, t.dosyalar.size, Bicim.bayt(t.toplam)))
                    t.dosyalar.take(5).forEach { Text("· ${it.ad}", style = MaterialTheme.typography.bodySmall) }
                }
            },
            confirmButton = { Button(onClick = { app.aktar.decide(t.aid, true) }) { Text(Metin.KABUL) } },
            dismissButton = { TextButton(onClick = { app.aktar.decide(t.aid, false) }) { Text(Metin.RED) } },
        )
    }
}

@Composable
private fun Durum(bagli: Boolean, metin: String) {
    val r = LocalRenk.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(8.dp).clip(RoundedCornerShape(4.dp)).background(if (bagli) r.acc else r.ink3))
        Spacer(Modifier.width(6.dp))
        Text(metin, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
fun HapSecici(items: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    val r = LocalRenk.current
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(999.dp)).background(r.cam).border(1.dp, r.kenar, RoundedCornerShape(999.dp)).padding(4.dp)) {
        items.forEachIndexed { i, s ->
            val sel = i == selected
            Box(
                Modifier.weight(1f).height(34.dp).clip(RoundedCornerShape(999.dp))
                    .background(if (sel) r.accs else Color.Transparent).clickable { onSelect(i) },
                contentAlignment = Alignment.Center,
            ) { Text(s, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Medium, color = if (sel) r.ink else r.ink2) }
        }
    }
}

/** 0 iyi, 1 uyari, 2 kritik. Pilde tersine isler: azaldikca kotulesir. */
internal fun yukSeviyesi(oran: Float, azKotu: Boolean = false): Int =
    if (azKotu) when { oran <= 0.1f -> 2; oran <= 0.2f -> 1; else -> 0 }
    else when { oran >= 0.9f -> 2; oran >= 0.75f -> 1; else -> 0 }

@Composable
fun Karo(baslik: String, deger: String, alt: String? = null, oran: Float? = null, modifier: Modifier = Modifier, azKotu: Boolean = false) {
    val r = LocalRenk.current
    Column(modifier.clip(Yuvarlak).background(r.cam).border(1.dp, r.kenar, Yuvarlak).padding(14.dp)) {
        Text(baslik, style = MaterialTheme.typography.bodySmall)
        Spacer(Modifier.height(4.dp))
        Text(deger, fontSize = 22.sp, fontWeight = FontWeight.Bold, color = r.ink)
        if (oran != null) {
            Spacer(Modifier.height(8.dp))
            LinearProgressIndicator(
                progress = { oran.coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(3.dp)),
                color = when (yukSeviyesi(oran, azKotu)) { 2 -> r.cr; 1 -> r.wa; else -> r.acc }, trackColor = r.track,
            )
        }
        if (alt != null) { Spacer(Modifier.height(6.dp)); Text(alt, style = MaterialTheme.typography.bodySmall) }
    }
}

@Composable
fun SnapshotKarolari(s: Snapshot?, kendi: Boolean, ust: (@Composable () -> Unit)? = null) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        ust?.invoke()
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (kendi) {
                val c = s?.cpu
                Karo(Metin.CPU, c?.let { "%${it.total}" } ?: Metin.YOK, c?.let { "${it.cores.size} çekirdek" }, c?.total?.div(100f), Modifier.weight(1f))
            }
            val m = s?.mem
            Karo(Metin.BELLEK, m?.let { Bicim.bayt(it.used) } ?: Metin.YOK, m?.let { "/ ${Bicim.bayt(it.total)}" }, m?.let { it.used.toFloat() / it.total }, Modifier.weight(1f))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val d = s?.disk
            Karo(Metin.DISK, d?.let { Bicim.bayt(it.used) } ?: Metin.YOK, d?.let { "/ ${Bicim.bayt(it.total)}" }, d?.let { it.used.toFloat() / it.total }, Modifier.weight(1f))
            val b = s?.battery
            Karo(
                Metin.PIL, b?.let { "%${it.level}" } ?: Metin.YOK,
                b?.let { listOfNotNull(if (it.charging) Metin.SARJ else Metin.PILDE, it.minutes?.let { m -> Bicim.sure(m * 60L) }, it.temp?.let { t -> "%.1f °C".format(t) }).joinToString(" · ") },
                b?.level?.div(100f), Modifier.weight(1f), azKotu = true,
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val n = s?.net
            Karo(Metin.AG, n?.let { "↓ ${Bicim.bayt(it.down)}/sn" } ?: Metin.YOK, n?.let { "↑ ${Bicim.bayt(it.up)}/sn" }, modifier = Modifier.weight(1f))
            Karo(Metin.CALISMA, s?.uptime?.let { Bicim.sure(it) } ?: Metin.YOK, modifier = Modifier.weight(1f))
        }
        val sen = s?.sensor
        val thermal = s?.thermal
        if (sen != null || thermal != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (sen != null) {
                    Karo(Metin.SICAKLIK, sen.sicaklik?.let { "%.0f °C".format(it) } ?: Metin.YOK, modifier = Modifier.weight(1f))
                    Karo(Metin.FAN, sen.fanRpm.firstOrNull()?.let { "$it rpm" } ?: Metin.YOK, modifier = Modifier.weight(1f))
                }
                if (thermal != null) Karo(Metin.TERMAL, thermal, modifier = Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun TelefonSekmesi(app: NabizUygulama) {
    val k by app.sunucu.state.collectAsState()
    val r = LocalRenk.current
    if (k.baglanti != Baglanti.BAGLI) {
        Column(Modifier.fillMaxWidth().clip(Yuvarlak).background(r.cam).border(1.dp, r.kenar, Yuvarlak).padding(18.dp)) {
            Text(Metin.BEKLIYOR, style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(6.dp))
            Text(Metin.BEKLIYOR_ACIKLAMA, style = MaterialTheme.typography.bodySmall)
            k.uyari?.let { Spacer(Modifier.height(8.dp)); Text(it, color = r.cr, fontSize = 13.sp) }
            Spacer(Modifier.height(8.dp))
            Text(Metin.dinleniyor(k.port), style = MaterialTheme.typography.bodySmall)
        }
        return
    }
    SnapshotKarolari(k.telefonSnap, kendi = false) {
        Column {
            Text(listOfNotNull(k.telefonAdi, k.telefonModel).joinToString(" · "), style = MaterialTheme.typography.titleMedium)
            Text("${Metin.GECIKME}: ${k.rttMs?.let { "$it ms" } ?: Metin.YOK}", style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun AktarSekmesi(app: NabizUygulama, onPickFiles: () -> Unit) {
    val r = LocalRenk.current
    val k by app.sunucu.state.collectAsState()
    val satirlar by app.aktar.satirlar.collectAsState()
    var link by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(
            Modifier.fillMaxWidth().clip(Yuvarlak).background(r.cam).border(1.dp, r.kenar, Yuvarlak).padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(Metin.AKTAR_BIRAK, style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onPickFiles, enabled = k.baglanti == Baglanti.BAGLI) { Text(Metin.AKTAR_SEC) }
                TextButton(onClick = { app.aktar.openFolder() }) { Text(Metin.KLASORU_AC) }
            }
            if (k.baglanti != Baglanti.BAGLI) Text(Metin.AKTAR_BAGLI_DEGIL, style = MaterialTheme.typography.bodySmall)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(link, { link = it }, label = { Text(Metin.LINK_ALANI) }, singleLine = true, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(8.dp))
            Button(onClick = { if (app.pano.sendLink(link)) link = "" }, enabled = k.baglanti == Baglanti.BAGLI) { Text(Metin.LINK_GONDER) }
        }
        satirlar.forEach { s ->
            Column(Modifier.fillMaxWidth().clip(Yuvarlak).background(r.cam).border(1.dp, r.kenar, Yuvarlak).padding(12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text((if (s.yon == AktarYon.GELEN) "↓ " else "↑ ") + s.baslik, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f), color = r.ink)
                    Text(
                        when (s.durum) {
                            AktarDurum.ONAY_BEKLIYOR -> Metin.AKTAR_BEKLIYOR
                            AktarDurum.AKTARILIYOR -> "${Bicim.bayt(s.aktarilan)} / ${Bicim.bayt(s.toplam)}"
                            AktarDurum.TAMAM -> Metin.AKTAR_TAMAM
                            AktarDurum.HATA -> Metin.AKTAR_HATA
                            AktarDurum.REDDEDILDI -> Metin.AKTAR_REDDEDILDI
                            AktarDurum.IPTAL -> Metin.IPTAL
                        },
                        style = MaterialTheme.typography.bodySmall,
                    )
                    if (s.durum == AktarDurum.AKTARILIYOR || s.durum == AktarDurum.ONAY_BEKLIYOR) {
                        TextButton(onClick = { app.aktar.cancel(s.aid) }) { Text(Metin.IPTAL) }
                    }
                }
                if (s.durum == AktarDurum.AKTARILIYOR && s.toplam > 0) {
                    LinearProgressIndicator(
                        progress = { (s.aktarilan.toFloat() / s.toplam).coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(3.dp)), color = r.acc, trackColor = r.track,
                    )
                }
            }
        }
    }
}

@Composable
private fun AyarlarSekmesi(app: NabizUygulama) {
    val r = LocalRenk.current
    val a by app.ayarlar.state.collectAsState()
    val k by app.sunucu.state.collectAsState()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Anahtar(Metin.AYAR_PANO, a.ortakPano, Metin.AYAR_PANO_ACIKLAMA) { v -> app.ayarlar.update { it.copy(ortakPano = v) } }
        Anahtar(Metin.AYAR_LINK, a.linkAc) { v -> app.ayarlar.update { it.copy(linkAc = v) } }
        Anahtar(Metin.AYAR_AKTAR, a.aktar) { v -> app.ayarlar.update { it.copy(aktar = v) } }
        Anahtar(Metin.AYAR_OTO, a.otoKabul) { v -> app.ayarlar.update { it.copy(otoKabul = v) } }
        Anahtar(Metin.AYAR_EKRAN, a.ekranOtoKabul) { v -> app.ayarlar.update { it.copy(ekranOtoKabul = v) } }
        Text(Metin.AYAR_TEMA, style = MaterialTheme.typography.bodySmall)
        val temalar = listOf("sistem", "koyu", "acik")
        HapSecici(listOf(Metin.TEMA_SISTEM, Metin.TEMA_KOYU, Metin.TEMA_ACIK), temalar.indexOf(a.tema).coerceAtLeast(0)) { i ->
            app.ayarlar.update { it.copy(tema = temalar[i]) }
        }
        Spacer(Modifier.height(8.dp))
        Text(k.pinliAd?.let { Metin.eslesmis(it.ifBlank { Metin.SEKME_TELEFON }) } ?: Metin.ESLESMIS_YOK, color = r.ink)
        if (k.pinliAd != null) {
            Button(onClick = { app.sunucu.forget() }, colors = ButtonDefaults.buttonColors(containerColor = r.cr, contentColor = Color.White)) { Text(Metin.ESLESMEYI_SIL) }
        }
        Text(Metin.dinleniyor(k.port), style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun Anahtar(baslik: String, deger: Boolean, aciklama: String? = null, onChange: (Boolean) -> Unit) {
    val r = LocalRenk.current
    Row(
        Modifier.fillMaxWidth().clip(Yuvarlak).background(r.cam).border(1.dp, r.kenar, Yuvarlak).padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(baslik, color = r.ink, fontSize = 14.sp)
            if (aciklama != null) Text(aciklama, style = MaterialTheme.typography.bodySmall)
        }
        Switch(deger, onChange, colors = SwitchDefaults.colors(checkedTrackColor = r.acc, checkedThumbColor = r.on))
    }
}
