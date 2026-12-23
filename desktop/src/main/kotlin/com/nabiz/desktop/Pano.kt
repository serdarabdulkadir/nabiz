package com.nabiz.desktop

import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.PeerMessage
import java.awt.Image
import java.awt.Toolkit
import java.awt.datatransfer.Clipboard
import java.awt.datatransfer.DataFlavor
import java.awt.datatransfer.StringSelection
import java.awt.datatransfer.Transferable
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.net.URI
import java.security.MessageDigest
import java.util.Base64
import javax.imageio.ImageIO
import kotlin.concurrent.fixedRateTimer

/** Pano ve link kurallari (bolum 18.1-18.2); saf, JVM testli. */
object PanoKurallari {
    const val MAX_METIN = 1 shl 20
    const val MAX_RESIM = 700 * 1024
    const val MAX_URL = 4096

    /** Parola yoneticisi isaretleri (Windows gecmis disi bicimi, KDE/macOS gizli turleri): bu pano gonderilmez. */
    private val gizli = listOf(
        "excludeclipboardcontentfrommonitorprocessing", "canincludeinclipboardhistory", "x-kde-passwordmanagerhint",
        "org.nspasteboard.concealedtype", "org.nspasteboard.transienttype", "com.agilebits.onepassword",
    )

    fun isSensitive(flavorNames: List<String>): Boolean = flavorNames.any { n -> val l = n.lowercase(); gizli.any { l.contains(it) } }

    fun metinUygun(s: String): Boolean = s.isNotEmpty() && s.toByteArray(Charsets.UTF_8).size <= MAX_METIN

    /** Yalniz http/https, en cok 4096 karakter. */
    fun linkUygun(url: String): Boolean {
        if (url.length > MAX_URL) return false
        return try {
            val u = URI(url)
            (u.scheme.equals("http", true) || u.scheme.equals("https", true)) && !u.host.isNullOrBlank()
        } catch (_: Exception) { false }
    }

    fun sha(b: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }
}

/**
 * Ortak pano (bolum 18.1): sistem panosu 0,5 sn'de bir yoklanir, degisince telefona gider; gelen pano yazilir ve
 * geri yollanmasin diye son icerik ozeti tutulur. Icerik diske ve gunluge yazilmaz.
 */
class Pano(private val sunucu: Sunucu, private val ayarlar: Ayarlar) {
    private val clip: Clipboard? = try { Toolkit.getDefaultToolkit().systemClipboard } catch (_: Throwable) { null }
    @Volatile private var lastHash: String? = null
    @Volatile private var primed = false

    fun start() {
        if (clip == null) return
        fixedRateTimer("pano", daemon = true, period = 500) { poll() }
    }

    private fun poll() {
        val c = clip ?: return
        val t: Transferable = try { c.getContents(null) } catch (_: Throwable) { return } ?: return
        val flavors = try { t.transferDataFlavors.toList() } catch (_: Throwable) { return }
        val names = flavors.flatMap { listOf(it.mimeType, it.humanPresentableName.orEmpty()) }
        val msg: Pair<String, () -> PeerMessage?>? = when {
            flavors.contains(DataFlavor.stringFlavor) -> {
                val s = try { t.getTransferData(DataFlavor.stringFlavor) as? String } catch (_: Throwable) { null } ?: return
                PanoKurallari.sha(s.toByteArray(Charsets.UTF_8)) to {
                    if (PanoKurallari.metinUygun(s)) PeerMessage.Pano("metin", metin = s, ts = System.currentTimeMillis()) else null
                }
            }
            flavors.contains(DataFlavor.imageFlavor) -> {
                val img = try { t.getTransferData(DataFlavor.imageFlavor) as? Image } catch (_: Throwable) { null } ?: return
                val bi = toBuffered(img) ?: return
                signature(bi) to {
                    val png = ByteArrayOutputStream().also { ImageIO.write(bi, "png", it) }.toByteArray()
                    if (png.size <= PanoKurallari.MAX_RESIM) PeerMessage.Pano("resim", resim = Base64.getEncoder().encodeToString(png), ts = System.currentTimeMillis()) else null
                }
            }
            else -> null
        }
        if (msg == null) return
        val (hash, build) = msg
        if (hash == lastHash) return
        lastHash = hash
        // Ilk okuma: uygulama acilmadan once kopyalanan icerik gonderilmez.
        if (!primed) { primed = true; return }
        val esler = sunucu.bagliEsler()
        if (!ayarlar.value.ortakPano || esler.isEmpty() || PanoKurallari.isSensitive(names)) return
        build()?.let { m -> esler.forEach { sunucu.send(it, m) } }
    }

    /** Telefondan gelen pano / link; yanit yalniz isteyene. Gelen pano baska ese iletilmez. */
    fun handle(es: EsId, m: PeerMessage) {
        when (m) {
            is PeerMessage.Pano -> if (ayarlar.value.ortakPano) write(m) else sunucu.send(es, PeerMessage.Err("kapali", "", m.id))
            is PeerMessage.LinkAc -> if (!ayarlar.value.linkAc) sunucu.send(es, PeerMessage.Err("kapali", "", m.id)) else openLink(m.url)
            else -> Unit
        }
    }

    private fun write(m: PeerMessage.Pano) {
        val c = clip ?: return
        try {
            when (m.tur) {
                "metin" -> {
                    val s = m.metin ?: return
                    lastHash = PanoKurallari.sha(s.toByteArray(Charsets.UTF_8))
                    c.setContents(StringSelection(s), null)
                }
                "resim" -> {
                    val raw = Base64.getDecoder().decode(m.resim ?: return)
                    if (raw.size > PanoKurallari.MAX_RESIM) return
                    val bi = ImageIO.read(ByteArrayInputStream(raw)) ?: return
                    lastHash = signature(bi)
                    c.setContents(ImageSelection(bi), null)
                }
            }
        } catch (_: Throwable) { }
    }

    private fun openLink(url: String) {
        if (!PanoKurallari.linkUygun(url)) return
        try { java.awt.Desktop.getDesktop().browse(URI(url)) } catch (_: Throwable) {
            // Linux'ta Desktop API yoksa xdg-open.
            if (Platform.isLinux) try { ProcessBuilder("xdg-open", url).start() } catch (_: Exception) { }
        }
    }

    /** Arayuz: bilgisayardan telefona link (bolum 18.2). */
    fun sendLink(url: String): Boolean {
        val u = url.trim()
        if (!PanoKurallari.linkUygun(u)) return false
        val es = sunucu.hedef() ?: return false
        return sunucu.send(es, PeerMessage.LinkAc(u))
    }

    private fun toBuffered(img: Image): BufferedImage? {
        if (img is BufferedImage) return img
        val w = img.getWidth(null); val h = img.getHeight(null)
        if (w <= 0 || h <= 0) return null
        return BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB).also { it.createGraphics().apply { drawImage(img, 0, 0, null); dispose() } }
    }

    /** Ucuz gorsel ozeti (boyut + seyrek piksel ornegi): her 0,5 sn'de PNG kodlamamak icin. */
    private fun signature(bi: BufferedImage): String {
        val md = MessageDigest.getInstance("SHA-256")
        md.update("${bi.width}x${bi.height}".toByteArray())
        val step = maxOf(1, (bi.width.toLong() * bi.height / 20_000).toInt())
        var i = 0L
        val total = bi.width.toLong() * bi.height
        val b = ByteArray(4)
        while (i < total) {
            val p = bi.getRGB((i % bi.width).toInt(), (i / bi.width).toInt())
            b[0] = (p ushr 24).toByte(); b[1] = (p ushr 16).toByte(); b[2] = (p ushr 8).toByte(); b[3] = p.toByte()
            md.update(b)
            i += step
        }
        return "img:" + md.digest().joinToString("") { "%02x".format(it) }
    }

    private class ImageSelection(private val img: Image) : Transferable {
        override fun getTransferDataFlavors() = arrayOf(DataFlavor.imageFlavor)
        override fun isDataFlavorSupported(f: DataFlavor) = f == DataFlavor.imageFlavor
        override fun getTransferData(f: DataFlavor): Any = if (f == DataFlavor.imageFlavor) img else throw java.awt.datatransfer.UnsupportedFlavorException(f)
    }
}
