package com.nabiz.desktop

import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Tray
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.PeerMessage
import com.nabiz.desktop.ui.AnaEkran
import com.nabiz.desktop.ui.NabizTema
import kotlinx.coroutines.delay
import java.awt.FileDialog
import java.awt.datatransfer.DataFlavor
import java.awt.dnd.DnDConstants
import java.awt.dnd.DropTarget
import java.awt.dnd.DropTargetDropEvent
import java.io.File

/** Uygulama bilesenleri: kimlik, olcum, kanal sunucusu, kesif, Aktar, pano. */
class NabizUygulama {
    val ayarlar = Ayarlar()
    val kimlik = Kimlik()
    private val olcum = Olcum()
    lateinit var aktar: Aktar
    lateinit var pano: Pano
    val sunucu: Sunucu = Sunucu(kimlik, olcum, onMessage = ::dispatch)
    private val udp = UdpYanitlayici(kimlik.cihazId, Platform.deviceName) { sunucu.state.value.port }
    private val mdns = MdnsYayin(kimlik.cihazId, Platform.deviceName)

    init {
        aktar = Aktar(sunucu, ayarlar)
        pano = Pano(sunucu, ayarlar)
    }

    private fun dispatch(es: EsId, m: PeerMessage) {
        when (m) {
            is PeerMessage.AktarTeklif, is PeerMessage.AktarYanit, is PeerMessage.AktarIptal, is PeerMessage.AktarBitti -> aktar.handle(es, m)
            is PeerMessage.Pano, is PeerMessage.LinkAc -> pano.handle(es, m)
            else -> Unit // Telefona ozel diger mesajlar (bildirim, arama, medya) ilk surumde gosterilmez.
        }
    }

    fun start() {
        sunucu.start()
        aktar.start()
        udp.start()
        mdns.start(sunucu.state.value.port)
        pano.start()
    }

    fun stop() {
        mdns.stop(); udp.stop(); aktar.stop(); sunucu.stop()
    }
}

fun main() {
    // Simgeye ikinci kez basilinca yeni kopya acilmaz; calisan kopya penceresini gosterir.
    val tek = TekKopya(Platform.dataDir)
    if (!tek.al()) { tek.goster(); return }
    val app = NabizUygulama()
    app.start()
    application {
        var acik by remember { mutableStateOf(true) }
        val ayar by app.ayarlar.state.collectAsState()
        val icon = painterResource("icon_32x32.png")
        LaunchedEffect(acik) { app.sunucu.setPanelOpen(acik) }
        LaunchedEffect(Unit) { while (true) { delay(700); if (tek.istekVar()) acik = true } }
        Tray(
            icon = icon,
            tooltip = Metin.UYGULAMA,
            onAction = { acik = true },
            menu = {
                Item(Metin.GOSTER, onClick = { acik = true })
                Item(Metin.CIKIS, onClick = { app.stop(); exitApplication() })
            },
        )
        if (acik) {
            Window(
                onCloseRequest = { acik = false }, // Pencere kapaninca tepside calismaya devam eder.
                title = Metin.UYGULAMA,
                icon = painterResource("icon_128x128@2x.png"),
                state = rememberWindowState(width = 480.dp, height = 680.dp),
            ) {
                LaunchedEffect(Unit) {
                    // Surukle-birak ile gonderme (Aktar).
                    window.dropTarget = object : DropTarget() {
                        @Synchronized
                        override fun drop(e: DropTargetDropEvent) {
                            try {
                                e.acceptDrop(DnDConstants.ACTION_COPY)
                                @Suppress("UNCHECKED_CAST")
                                val files = e.transferable.getTransferData(DataFlavor.javaFileListFlavor) as? List<File> ?: return
                                app.aktar.send(files)
                                e.dropComplete(true)
                            } catch (_: Exception) { e.dropComplete(false) }
                        }
                    }
                }
                NabizTema(ayar.tema) {
                    AnaEkran(app, onPickFiles = {
                        val d = FileDialog(window, Metin.AKTAR_SEC, FileDialog.LOAD).apply { isMultipleMode = true; isVisible = true }
                        val files = d.files?.toList().orEmpty()
                        if (files.isNotEmpty()) app.aktar.send(files)
                    })
                }
            }
        }
    }
}
