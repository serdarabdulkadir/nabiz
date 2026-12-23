package com.nabiz.desktop

import com.nabiz.android.peer.CloseReason
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.EsListesi
import com.nabiz.android.peer.PeerEvent
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.PeerRole
import com.nabiz.android.peer.PeerSession
import com.nabiz.android.peer.RttTracker
import com.nabiz.android.peer.Snapshot
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.Timer
import kotlin.concurrent.fixedRateTimer
import kotlin.concurrent.thread

enum class Baglanti { BEKLIYOR, ESLESIYOR, BAGLI }

data class KanalDurumu(
    val port: Int = 0,
    val baglanti: Baglanti = Baglanti.BEKLIYOR,
    /** Ilk eslesmede gosterilen 6 haneli kod (bolum 6). */
    val sas: String? = null,
    val sasAd: String = "",
    val telefonAdi: String? = null,
    val telefonModel: String? = null,
    val telefonSnap: Snapshot? = null,
    val rttMs: Int? = null,
    val pinliAd: String? = null,
    /** Son kapanis nedeni (kullaniciya kisa uyari); bagli iken null. */
    val uyari: String? = null,
)

/**
 * Masaustu SUNUCU rolu (protokol bolum 1: `rol:"mac"`, `hello.platform` windows/linux). TCP 47821 (doluysa sistem portu),
 * es basina tek oturum + en cok 1 aday (bolum 11, 26), el sikisma 10 sn, SAS 60 sn, ping 15 sn, 45 sn sessizlikte kapanis.
 * Essiz genel gonderim yoktur: her cagri es ister.
 */
class Sunucu(
    private val kimlik: Kimlik,
    private val olcum: Olcum,
    /** Oturum kuruldu / kapandi ve gelen mesajlar (Aktar, pano, link) icin. */
    private val onMessage: (EsId, PeerMessage) -> Unit,
    private val onSessionChange: () -> Unit = {},
) {
    companion object {
        const val PORT = 47821
        private const val HANDSHAKE_MS = 10_000L
        private const val SAS_MS = 60_000L
        private const val PING_MS = 15_000L
        private const val IDLE_MS = 45_000L
    }

    private val _state = MutableStateFlow(KanalDurumu(pinliAd = kimlik.birincil()?.ad))
    val state: StateFlow<KanalDurumu> = _state

    private val rng = SecureRandom()
    private var server: ServerSocket? = null
    private var timer: Timer? = null
    private val lock = Any()
    private val aktif = LinkedHashMap<EsId, Conn>()
    private var candidate: Conn? = null
    @Volatile private var panelAcik = false

    /** Kendi snapshot'i (son olcum); arayuz de buradan okur. */
    private val _own = MutableStateFlow<Snapshot?>(null)
    val own: StateFlow<Snapshot?> = _own

    private inner class Conn(val socket: Socket) {
        val session = PeerSession(
            PeerRole.MAC, kimlik.privateKey, kimlik.publicKey, Platform.deviceName, null,
            ByteArray(16).also { rng.nextBytes(it) },
            PeerMessage.Hello(Platform.deviceName, Platform.APP_VERSION, 1, kimlik.cihazId, Platform.wire, olcum.model),
            pinliKume = kimlik.kabulKumesi(),
        )
        /** El sikismada alinan anahtar; dogrulanmadan (Ready / Paired oncesi) yetki sayilmaz. */
        val es: EsId? get() = session.peerKey?.let(EsId::of)
        val opened = System.currentTimeMillis()
        @Volatile var lastRx = System.currentTimeMillis()
        @Volatile var lastPing = 0L
        @Volatile var lastStats = 0L
        @Volatile var intervalSn = 10
        @Volatile var closed = false
        val rtt = RttTracker()

        /**
         * Olaylari sirayla isler. Ready'nin ardindan gelen sifreli hello once yazilmali (sayac sirasi), bu yuzden
         * oturum kurulum eylemleri (sub/stats/ping) olay listesi bittikten sonra yapilir. Cagiran `session` kilidini tutar.
         */
        fun handle(events: List<PeerEvent>) {
            var ready = false
            for (e in events) when (e) {
                is PeerEvent.Send -> write(e.bytes)
                is PeerEvent.SasRequired -> onSas(this, e.code)
                is PeerEvent.Paired -> {
                    if (kimlik.eslestir(e.peerPub, e.peerName) == null) shutdown()
                    else _state.update { it.copy(pinliAd = kimlik.birincil()?.ad) }
                }
                is PeerEvent.Ready -> ready = true
                is PeerEvent.Received -> { lastRx = System.currentTimeMillis(); onReceived(this, e.message) }
                is PeerEvent.Closed -> onClosed(this, e.reason)
            }
            if (ready) onReady(this)
        }

        /** Oturum cagrisi + yazim tek kilit altinda: sifreli sayac sirasi = yazim sirasi. */
        fun run(f: (PeerSession) -> List<PeerEvent>) = synchronized(session) { handle(f(session)) }

        fun write(b: ByteArray) {
            try {
                synchronized(this) { socket.getOutputStream().apply { write(b); flush() } }
            } catch (_: IOException) { shutdown() }
        }

        fun send(m: PeerMessage) = run { it.send(m) }

        fun shutdown() {
            if (closed) return
            closed = true
            try { socket.close() } catch (_: Exception) { }
            onGone(this)
        }
    }

    fun start() {
        val s = try {
            ServerSocket().apply { reuseAddress = true; bind(InetSocketAddress(PORT)) }
        } catch (_: IOException) {
            ServerSocket(0)
        }
        server = s
        _state.update { it.copy(port = s.localPort) }
        thread(isDaemon = true, name = "nabiz-dinleyici") {
            while (!s.isClosed) {
                val sock = try { s.accept() } catch (_: IOException) { break }
                accept(sock)
            }
        }
        timer = fixedRateTimer("nabiz-zaman", daemon = true, period = 1000) { tick() }
    }

    fun stop() {
        timer?.cancel()
        try { server?.close() } catch (_: Exception) { }
        synchronized(lock) { aktif.values + listOfNotNull(candidate) }.forEach { it.shutdown() }
    }

    private fun accept(sock: Socket) {
        sock.tcpNoDelay = true
        val c = Conn(sock)
        synchronized(lock) {
            // Bolum 11: en cok 1 aday; fazlasi hemen kapatilir.
            if (candidate != null) { try { sock.close() } catch (_: Exception) { }; return }
            candidate = c
        }
        thread(isDaemon = true, name = "nabiz-oturum") {
            try {
                c.run { it.start() }
                val ins = sock.getInputStream()
                val buf = ByteArray(64 * 1024)
                while (!c.closed) {
                    val n = ins.read(buf)
                    if (n < 0) break
                    if (n == 0) continue
                    c.run { it.receive(buf.copyOf(n)) }
                }
            } catch (_: IOException) {
            } finally {
                c.shutdown()
            }
        }
    }

    private fun onSas(c: Conn, code: String) {
        _state.update { it.copy(baglanti = Baglanti.ESLESIYOR, sas = code, sasAd = c.session.peerName) }
    }

    /** Arayuz: kullanici SAS kodunu onayladi / reddetti. */
    fun confirmSas(accepted: Boolean) {
        val c = synchronized(lock) { candidate } ?: return
        _state.update { it.copy(sas = null) }
        c.run { it.confirmSas(accepted) }
        if (!accepted) c.shutdown()
    }

    private fun onReady(c: Conn) {
        val es = c.es ?: return c.shutdown()
        val eskiler = synchronized(lock) {
            if (candidate === c) candidate = null
            // Bu arada unutulan (ya da kapanmis) oturum kaydedilmez.
            if (c.closed || kimlik.es(es) == null) null else {
                // Ayni esin eski oturumu hemen duser; tek es sinirinda baska oturum kalmaz.
                val dusen = aktif.filterKeys { it == es || EsListesi.enFazla == 1 }.values.toList()
                aktif.values.removeAll(dusen.toSet())
                aktif[es] = c
                dusen
            }
        } ?: return c.shutdown()
        eskiler.forEach { it.shutdown() }
        c.lastRx = System.currentTimeMillis()
        if (gorunen() === c) _state.update {
            it.copy(baglanti = Baglanti.BAGLI, sas = null, telefonAdi = c.session.peerName.ifBlank { null }, uyari = null, rttMs = null)
        }
        // Bolum 7: hello (oturumdan) sonra sub, hemen stats ve ping.
        c.send(PeerMessage.Sub(if (panelAcik) 2 else 10))
        sendStats(c)
        sendPing(c)
        onSessionChange()
    }

    /** Arayuzdeki tek telefon alanlarinin kaynagi: birincil esin oturumu. */
    private fun gorunen(): Conn? {
        val b = kimlik.birincil()?.let { EsId.of(it.anahtar) }
        return synchronized(lock) { b?.let(aktif::get) ?: aktif.values.firstOrNull() }
    }

    private fun oturum(es: EsId): Conn? = synchronized(lock) { aktif[es] }

    private fun onReceived(c: Conn, m: PeerMessage) {
        val es = c.es ?: return
        // Mesaj yalniz dogrulanmis oturumdan gelir; SAS beklerken tutulan hello da cihazId'yi doldurur.
        if (m is PeerMessage.Hello) kimlik.cihazIdSabitle(es, m.cihazId)
        if (oturum(es) !== c) return
        val gorunur = gorunen() === c
        when (m) {
            is PeerMessage.Hello -> if (gorunur) _state.update { it.copy(telefonAdi = m.ad, telefonModel = m.model) }
            is PeerMessage.Ping -> c.send(PeerMessage.Pong(m.id))
            is PeerMessage.Pong -> c.rtt.onPong(m.id, System.nanoTime())?.let { ms -> if (gorunur) _state.update { it.copy(rttMs = ms) } }
            is PeerMessage.Stats -> if (gorunur) _state.update { it.copy(telefonSnap = m.snap) }
            is PeerMessage.Sub -> { c.intervalSn = m.aralikSn.coerceIn(1, 60); sendStats(c) }
            // Bilgisayar komutlari (kilitle/uyut) ilk surumde yok: kapali.
            is PeerMessage.Cmd -> c.send(PeerMessage.CmdResult(m.eylem, "kapali", m.id))
            is PeerMessage.Unknown -> c.send(PeerMessage.Err("bilinmeyen_tip", "", m.id))
            else -> onMessage(es, m)
        }
    }

    private fun onClosed(c: Conn, reason: CloseReason) {
        val uyari = when (reason) {
            CloseReason.KEY_CHANGED -> Metin.ANAHTAR_DEGISTI
            CloseReason.VERSION -> Metin.surumFarkli(c.session.peerVersion)
            CloseReason.TAAHHUTSUZ -> Metin.TELEFON_ESKI
            CloseReason.SAS_REJECTED -> Metin.ESLESME_REDDEDILDI
            else -> null
        }
        if (uyari != null) _state.update { it.copy(uyari = uyari) }
        c.shutdown()
    }

    private fun onGone(c: Conn) {
        val (wasActive, kalan) = synchronized(lock) {
            if (candidate === c) candidate = null
            aktif.values.remove(c) to aktif.isNotEmpty()
        }
        if (wasActive) {
            if (!kalan) _state.update { it.copy(baglanti = Baglanti.BEKLIYOR, telefonSnap = null, rttMs = null) }
            onSessionChange()
        } else if (_state.value.baglanti == Baglanti.ESLESIYOR) {
            _state.update { it.copy(baglanti = if (kalan) Baglanti.BAGLI else Baglanti.BEKLIYOR, sas = null) }
        }
    }

    private fun tick() {
        val now = System.currentTimeMillis()
        val (oturumlar, cand) = synchronized(lock) { aktif.values.toList() to candidate }
        if (cand != null) {
            val limit = if (cand.session.phase == PeerSession.Phase.AWAIT_SAS) SAS_MS else HANDSHAKE_MS
            if (now - cand.opened > limit) cand.shutdown()
        }
        // Panel kapaliyken de kendi olcumu 2 sn'de bir guncellenir (arayuz ve stats ayni ornegi kullanir).
        if (now / 1000 % 2 == 0L || panelAcik) _own.value = olcum.sample()
        for (a in oturumlar) {
            if (now - a.lastRx > IDLE_MS) { a.shutdown(); continue }
            if (now - a.lastPing >= PING_MS) sendPing(a)
            if (now - a.lastStats >= a.intervalSn * 1000L) sendStats(a)
        }
    }

    private fun sendStats(c: Conn) {
        c.lastStats = System.currentTimeMillis()
        val s = _own.value ?: olcum.sample().also { _own.value = it }
        c.send(PeerMessage.Stats(s))
    }

    private fun sendPing(c: Conn) {
        c.lastPing = System.currentTimeMillis()
        c.send(PeerMessage.Ping(c.rtt.onSent(System.nanoTime())))
    }

    /** Pencere acik/kapali: karsidan istenen aralik 2 / 10 sn (bolum 7). */
    fun setPanelOpen(open: Boolean) {
        if (panelAcik == open) return
        panelAcik = open
        synchronized(lock) { aktif.values.toList() }.forEach { it.send(PeerMessage.Sub(if (open) 2 else 10)) }
    }

    /** Oturumu hazir esler. */
    fun bagliEsler(): List<EsId> = synchronized(lock) { aktif.keys.toList() }

    /** Kullanicinin baslattigi gonderimlerin tek hedefi (birincil es); oturum yoksa null. */
    fun hedef(): EsId? = gorunen()?.es

    /** O esin oturumuna mesaj; oturum yoksa false. */
    fun send(es: EsId, m: PeerMessage): Boolean {
        val a = oturum(es) ?: return false
        a.send(m)
        return true
    }

    /** Aktar veri anahtari icin o esin oturum okm[0..64) degeri (bolum 13). */
    fun sessionKeyMaterial(es: EsId): ByteArray? = oturum(es)?.session?.sessionKeyMaterial

    /** O esin oturum adresi (veri baglantisi yalniz buradan kabul edilir). */
    fun peerAddress(es: EsId): InetAddress? = oturum(es)?.socket?.inetAddress

    /** Eslesmeyi sil (bolum 6): kayit silinir, o esin oturumu (ve bekleyen aday) kapanir. Kayit diskten silinemediyse false. */
    fun forget(es: EsId? = kimlik.birincil()?.let { EsId.of(it.anahtar) }): Boolean {
        val silindi = try { es?.let(kimlik::unut); true } catch (_: IOException) {
            System.err.println("Nabiz: eslesme kaydi diskten silinemedi")
            false
        }
        _state.update { it.copy(pinliAd = kimlik.birincil()?.ad) }
        synchronized(lock) { listOfNotNull(es?.let(aktif::get), candidate) }.forEach { it.shutdown() }
        return silindi
    }
}
