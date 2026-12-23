package com.nabiz.desktop

import com.nabiz.android.peer.AktarControl
import com.nabiz.android.peer.AktarControlCodec
import com.nabiz.android.peer.AktarCrypto
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarFrameReader
import com.nabiz.android.peer.AktarNames
import com.nabiz.android.peer.AktarPartial
import com.nabiz.android.peer.AktarReceiver
import com.nabiz.android.peer.AktarRole
import com.nabiz.android.peer.AktarSecureChannel
import com.nabiz.android.peer.AktarSender
import com.nabiz.android.peer.AktarSpace
import com.nabiz.android.peer.AktarStorage
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.FileAktarPartial
import com.nabiz.android.peer.PeerMessage
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.fixedRateTimer
import kotlin.concurrent.thread

enum class AktarYon { GELEN, GIDEN }
enum class AktarDurum { ONAY_BEKLIYOR, AKTARILIYOR, TAMAM, HATA, REDDEDILDI, IPTAL }

data class AktarSatir(
    val aid: String, val yon: AktarYon, val baslik: String, val toplam: Long, val aktarilan: Long = 0,
    val durum: AktarDurum, val konum: String? = null,
)

/** Klasor + `.nabizpart` yarim dosyalari (bolum 13). `partKey` ayni adli eszamanli aktarimlari ayirir. */
class KlasorDepo(private val dir: File) : AktarStorage {
    private val parts = ConcurrentHashMap<String, AktarPartial>()

    override fun freeBytes(): Long {
        var d: File? = dir
        while (d != null && !d.exists()) d = d.parentFile
        return d?.usableSpace ?: 0L
    }

    override fun partial(aid: String, f: AktarFile): AktarPartial = parts.getOrPut("$aid/${f.fid}") {
        FileAktarPartial(dir, AktarNames.sanitize(f.ad), "${aid.take(8)}-${f.fid}")
    }
}

/**
 * Aktar (protokol bolum 13): kontrol mesajlari sifreli kanaldan, veri 47823 (doluysa sistem portu) baglantisindan.
 * Yon ne olursa olsun telefon bu porta baglanir; masaustu veri sunucusudur.
 */
class Aktar(private val sunucu: Sunucu, private val ayarlar: Ayarlar, private val klasor: File = Platform.downloadDir) {
    companion object {
        const val DATA_PORT = 47823
        private const val TEKLIF_MS = 120_000L
        private const val YARIM_MS = 10 * 60_000L
    }

    private val depo = KlasorDepo(klasor)
    private val receivers = ConcurrentHashMap<String, AktarReceiver>()
    private val senders = ConcurrentHashMap<String, Giden>()
    private val lastActivity = ConcurrentHashMap<String, Long>()
    /** `aid` teklifin geldigi / gittigi ese baglidir (bolum 26.5). */
    private val sahip = ConcurrentHashMap<String, EsId>()
    private var server: ServerSocket? = null
    private var dataPort = DATA_PORT

    private val _satirlar = MutableStateFlow<List<AktarSatir>>(emptyList())
    val satirlar: StateFlow<List<AktarSatir>> = _satirlar

    /** Onay bekleyen gelen teklif (arayuz onay penceresi gosterir). */
    private val _bekleyen = MutableStateFlow<List<PeerMessage.AktarTeklif>>(emptyList())
    val bekleyen: StateFlow<List<PeerMessage.AktarTeklif>> = _bekleyen

    private class Giden(val teklif: PeerMessage.AktarTeklif, val paths: Map<Int, File>, val sentAt: Long) {
        @Volatile var accepted = false
        @Volatile var cancelled = false
        @Volatile var atla: Set<Int> = emptySet()
        @Volatile var sender: AktarSender? = null
    }

    fun start() {
        val s = try {
            ServerSocket().apply { reuseAddress = true; receiveBufferSize = 1 shl 20; bind(InetSocketAddress(DATA_PORT)) }
        } catch (_: IOException) { ServerSocket(0) }
        server = s
        dataPort = s.localPort
        thread(isDaemon = true, name = "aktar-dinleyici") {
            while (!s.isClosed) {
                val sock = try { s.accept() } catch (_: IOException) { break }
                thread(isDaemon = true, name = "aktar-veri") { serveData(sock) }
            }
        }
        fixedRateTimer("aktar-zaman", daemon = true, period = 5_000) { sweep() }
    }

    fun stop() { try { server?.close() } catch (_: Exception) { } }

    private fun portField(): Int? = if (dataPort != DATA_PORT) dataPort else null

    private fun setRow(aid: String, f: (AktarSatir) -> AktarSatir) =
        _satirlar.update { list -> list.map { if (it.aid == aid) f(it) else it } }

    private fun addRow(r: AktarSatir) = _satirlar.update { (listOf(r) + it.filter { x -> x.aid != r.aid }).take(30) }

    // --- Kontrol mesajlari (Sunucu'dan) ---

    fun handle(es: EsId, m: PeerMessage) {
        when (m) {
            is PeerMessage.AktarTeklif -> onOffer(es, m)
            // Baska esten gelen ayni aid'li yanit / iptal / bitti yok sayilir.
            is PeerMessage.AktarYanit -> if (sahip[m.aid] == es) onAnswer(m)
            is PeerMessage.AktarIptal -> if (sahip[m.aid] == es) onCancel(m.aid)
            is PeerMessage.AktarBitti -> if (sahip[m.aid] == es) onDone(m)
            else -> Unit
        }
    }

    private fun yolla(aid: String, m: PeerMessage) = sahip[aid]?.let { sunucu.send(it, m) } ?: false

    private fun onOffer(es: EsId, t: PeerMessage.AktarTeklif) {
        fun red(neden: String) { sunucu.send(es, PeerMessage.AktarYanit(t.aid, false, neden)) }
        if (sahip[t.aid]?.let { it != es } == true) return red("reddedildi")
        val a = ayarlar.value
        if (!a.aktar || t.oto == "yedek") return red("kapali")
        val gercek = AktarSpace.guvenliToplam(t.dosyalar.map { it.boyut }, t.toplam)
        if (gercek == null || !AktarSpace.enough(gercek, depo.freeBytes())) return red("yer_yok")
        if (sahip.putIfAbsent(t.aid, es)?.let { it != es } == true) return red("reddedildi")
        val baslik = if (t.dosyalar.size == 1) t.dosyalar[0].ad else "${t.dosyalar.size} dosya"
        addRow(AktarSatir(t.aid, AktarYon.GELEN, baslik, gercek, durum = AktarDurum.ONAY_BEKLIYOR))
        val oto = a.otoKabul || (t.oto == "ekran" && a.ekranOtoKabul)
        if (oto) accept(t) else _bekleyen.update { it + t }
    }

    /** Arayuz: gelen teklife karar. */
    fun decide(aid: String, kabul: Boolean) {
        val t = _bekleyen.value.firstOrNull { it.aid == aid } ?: return
        _bekleyen.update { list -> list.filter { it.aid != aid } }
        if (kabul) accept(t) else {
            yolla(aid, PeerMessage.AktarYanit(aid, false, "reddedildi"))
            setRow(aid) { it.copy(durum = AktarDurum.REDDEDILDI) }
        }
    }

    private fun accept(t: PeerMessage.AktarTeklif) {
        receivers[t.aid] = AktarReceiver(t.aid, t.dosyalar, depo) { _, _ -> progress(t.aid) }
        lastActivity[t.aid] = System.currentTimeMillis()
        setRow(t.aid) { it.copy(durum = AktarDurum.AKTARILIYOR) }
        yolla(t.aid, PeerMessage.AktarYanit(t.aid, true, port = portField()))
    }

    private fun progress(aid: String) {
        val r = receivers[aid] ?: return
        lastActivity[aid] = System.currentTimeMillis()
        setRow(aid) { it.copy(aktarilan = r.receivedBytes()) }
    }

    private fun onAnswer(y: PeerMessage.AktarYanit) {
        val g = senders[y.aid] ?: return
        if (!y.kabul) {
            senders.remove(y.aid)
            setRow(y.aid) { it.copy(durum = AktarDurum.REDDEDILDI) }
            return
        }
        g.atla = y.atla.toSet()
        g.accepted = true
        setRow(y.aid) { it.copy(durum = AktarDurum.AKTARILIYOR) }
    }

    private fun onCancel(aid: String) {
        _bekleyen.update { list -> list.filter { it.aid != aid } }
        receivers.remove(aid)?.abort()
        senders.remove(aid)?.let { it.cancelled = true; it.sender?.complete() }
        setRow(aid) { if (it.durum == AktarDurum.TAMAM) it else it.copy(durum = AktarDurum.IPTAL) }
    }

    private fun onDone(b: PeerMessage.AktarBitti) {
        val g = senders.remove(b.aid) ?: return
        g.sender?.complete()
        setRow(b.aid) { it.copy(durum = if (b.sonuc == "tamam") AktarDurum.TAMAM else AktarDurum.HATA, aktarilan = it.toplam) }
    }

    /** Arayuz: kullanici iptal etti. */
    fun cancel(aid: String) {
        if (receivers.containsKey(aid) || senders.containsKey(aid)) yolla(aid, PeerMessage.AktarIptal(aid))
        onCancel(aid)
    }

    // --- Gonderme ---

    /** Dosyalari tek ese teklif eder (surukle-birak / dosya sec). Oturum yoksa false. */
    fun send(files: List<File>, es: EsId? = sunucu.hedef()): Boolean {
        val list = files.filter { it.isFile && it.canRead() }
        if (list.isEmpty() || es == null || es !in sunucu.bagliEsler()) return false
        val aid = UUID.randomUUID().toString()
        val af = list.mapIndexed { i, f ->
            val tur = try { Files.probeContentType(f.toPath()) } catch (_: Exception) { null } ?: "application/octet-stream"
            AktarFile(i, f.name, f.length(), tur, f.lastModified().takeIf { it > 0 }?.div(1000))
        }
        val t = PeerMessage.AktarTeklif(aid, af, af.sumOf { it.boyut }, portField())
        sahip[aid] = es
        senders[aid] = Giden(t, af.associate { it.fid to list[it.fid] }, System.currentTimeMillis())
        addRow(AktarSatir(aid, AktarYon.GIDEN, if (list.size == 1) list[0].name else "${list.size} dosya", t.toplam, durum = AktarDurum.ONAY_BEKLIYOR))
        if (!sunucu.send(es, t)) { senders.remove(aid); setRow(aid) { it.copy(durum = AktarDurum.HATA) }; return false }
        return true
    }

    // --- Veri baglantisi ---

    private fun serveData(sock: Socket) {
        try {
            sock.tcpNoDelay = false
            sock.sendBufferSize = 1 shl 20
            sock.soTimeout = 30_000
            // Yalniz oturumu acik bir esin adresinden okunur (bolum 13).
            if (sunucu.bagliEsler().none { sunucu.peerAddress(it) == sock.inetAddress }) return
            val ins = BufferedInputStream(sock.getInputStream(), 1 shl 20)
            val out = BufferedOutputStream(sock.getOutputStream(), 1 shl 20)
            val first = AktarFrameReader.read(ins) ?: return
            val aid = (AktarControlCodec.decode(String(first, Charsets.UTF_8)) as? AktarControl.Baglan)?.aid ?: return
            // aid'in sahibi: adres ve anahtar onun oturumundan.
            val es = sahip[aid] ?: return
            if (sunucu.peerAddress(es) != sock.inetAddress) return
            val okm = sunucu.sessionKeyMaterial(es) ?: return
            val keys = AktarCrypto.deriveKeys(okm, aid)
            receivers[aid]?.let { r -> receive(aid, r, ins, out, keys); return }
            senders[aid]?.takeIf { it.accepted }?.let { g -> sendData(aid, g, ins, out, keys) }
        } catch (_: Exception) {
        } finally {
            try { sock.close() } catch (_: Exception) { }
        }
    }

    private fun receive(aid: String, r: AktarReceiver, ins: java.io.InputStream, out: java.io.OutputStream, keys: com.nabiz.android.peer.AktarKeys) {
        val (seal, open) = AktarCrypto.keysFor(AktarRole.RECEIVER, keys)
        val ch = AktarSecureChannel(ins, out, seal, open)
        try {
            if (r.serve(ch)) {
                receivers.remove(aid)
                // Ad ve degisme zamani korunur (bolum 13).
                r.locations.forEach { (fid, path) ->
                    r.files.firstOrNull { it.fid == fid }?.degisme?.let { File(path).setLastModified(it * 1000) }
                }
                val res = r.result()
                yolla(aid, res)
                val konum = r.locations.values.firstOrNull()
                setRow(aid) { it.copy(durum = if (res.sonuc == "tamam") AktarDurum.TAMAM else AktarDurum.HATA, aktarilan = it.toplam, konum = konum) }
            } else r.connectionLost()
        } catch (e: Exception) {
            r.connectionLost()
        }
        lastActivity[aid] = System.currentTimeMillis()
    }

    private fun sendData(aid: String, g: Giden, ins: java.io.InputStream, out: java.io.OutputStream, keys: com.nabiz.android.peer.AktarKeys) {
        val (seal, open) = AktarCrypto.keysFor(AktarRole.SENDER, keys)
        val ch = AktarSecureChannel(ins, out, seal, open)
        val files = g.teklif.dosyalar.filter { it.fid !in g.atla }
        val sent = LongArray(g.teklif.dosyalar.size)
        val s = AktarSender(
            files,
            open = { f -> FileInputStream(g.paths.getValue(f.fid)) },
            onProgress = { fid, n -> sent[fid] = n; setRow(aid) { it.copy(aktarilan = sent.sum()) } },
            isCancelled = { g.cancelled },
        )
        g.sender = s
        s.run(ch)
    }

    /** Yanitsiz teklif 2 dk sonra iptal; yarim alinan dosyalar 10 dk hareketsizlikte silinir. */
    private fun sweep() {
        val now = System.currentTimeMillis()
        for ((aid, g) in senders) {
            if (!g.accepted && now - g.sentAt > TEKLIF_MS) { yolla(aid, PeerMessage.AktarIptal(aid)); onCancel(aid) }
        }
        for ((aid, r) in receivers) {
            if (now - (lastActivity[aid] ?: now) > YARIM_MS) { receivers.remove(aid); r.abort(); setRow(aid) { it.copy(durum = AktarDurum.HATA) } }
        }
    }

    fun openFolder() {
        try {
            klasor.mkdirs()
            java.awt.Desktop.getDesktop().open(klasor)
        } catch (_: Exception) { }
    }
}
