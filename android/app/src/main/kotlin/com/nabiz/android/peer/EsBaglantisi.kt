package com.nabiz.android.peer

import com.nabiz.android.dil.t
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.security.PrivateKey
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

// Es basina baglanti (plan bolum 3, paket 5). android.* YOK: masaustu de kullanacak.

/** Kaynagi belli mesaj: akislar bunu tasir. */
data class EsMesaj<out T>(val es: EsId, val mesaj: T)

/** Gonderen her cagrinin kullandigi yol: eslesiz genel `send` yoktur. `NabizClient` uygular. */
interface EsYolu {
    /** Oturumu hazir esler. */
    fun hazirEsler(): List<EsId>
    fun hazirMi(es: EsId): Boolean = es in hazirEsler()
    fun gonder(es: EsId, m: PeerMessage)
    /** Varsayilan hedef (yedek, otomatik ekran goruntusu, kart). Eslesme yoksa null. */
    val birincil: EsId?
    /** Es basina izin (genel anahtarla VE'lenir). */
    fun izinli(es: EsId, ozellik: String): Boolean
    /** Genel anahtar degisti: birincil esin kaydina islenir. */
    fun izinYaz(ozellik: String, acik: Boolean)
}

enum class MacSource { LAN, HOTSPOT, LAST }

data class MacService(
    val serviceName: String, val id: String, val name: String, val host: InetAddress, val port: Int,
    val source: MacSource = MacSource.LAN,
    /** Son gorulme (epoch ms); 60 sn gorulmeyen listeden duser. */
    val lastSeen: Long = 0L,
)

class PinnedMac(val id: String, val name: String, val pub: ByteArray)

class PeerIdentity(val privateKey: PrivateKey, val publicBytes: ByteArray)

/** Son basarili oturumun Mac adresi (pinle birlikte; bolum 11). */
class SonAdres(val id: String, val host: String, val port: Int)

/** Bir baglantinin depodan istedigi (tek es gorunumu). */
interface EsDeposu {
    /** Beklenen es; null = pinsiz (eslesme akisi). */
    val eslesen: PinnedMac?
    fun identity(): PeerIdentity
    val deviceId: String
    var lastMac: SonAdres?
    var remoteAddress: String?
    var lastConnected: Long
    fun pin(mac: PinnedMac)
    fun cihazIdSabitle(anahtar: ByteArray, id: String)
}

/** Kesfin baglantiya gorunen yuzu. Tek sahibi vardir; `restart` istekleri orada birlesir ([KesifYenileme]). */
interface EsKesif {
    val found: StateFlow<List<MacService>>
    fun restart()
    fun forget(id: String)
    fun injectLast(id: String, name: String, host: InetAddress, port: Int)
}

/** Baglanti acma (testte sahte). Iki cagri da bagli tasima doner ya da istisna atar. */
interface EsTasima {
    fun tcp(host: InetAddress, port: Int, zamanAsimiMs: Int): FrameTransport {
        val sock = Socket()
        try {
            sock.tcpNoDelay = true      // zorunlu (bolum 11): Nagle + gecikmeli ACK RTT'yi ~500 ms yapiyordu
            sock.keepAlive = true
            sock.connect(InetSocketAddress(host, port), zamanAsimiMs)
        } catch (e: Exception) {
            try { sock.close() } catch (_: Exception) { }
            throw e
        }
        return TcpTransport(sock)
    }
    fun role(url: String): FrameTransport
}

/** Kesif yenileme isteklerini birlestirir: ilki hemen, `araMs` icindekiler tek gecikmeli yenilemeye toplanir. */
class KesifYenileme(
    private val yap: () -> Unit,
    private val araMs: Long = 5_000,
    private val simdi: () -> Long = { System.nanoTime() / 1_000_000 },
) {
    private var son: Long? = null
    private var bekleyen: Job? = null
    private var kapsam: CoroutineScope? = null

    @Synchronized fun basla(scope: CoroutineScope) { kapsam = scope }

    @Synchronized fun iste() {
        val t = simdi()
        val kalan = son?.let { it + araMs - t } ?: 0L
        if (kalan <= 0) { bekleyen?.cancel(); bekleyen = null; son = t; yap(); return }
        if (bekleyen?.isActive == true) return
        bekleyen = kapsam?.launch {
            delay(kalan)
            // Kilidi beklerken `sifirla` isi dusurmus olabilir: iptal edilen yenileme calismaz.
            synchronized(this@KesifYenileme) { if (isActive) { bekleyen = null; son = simdi(); yap() } }
        }
    }

    /** Ag degisti: bekleyen dusurulur, sonraki istek hemen calisir. */
    @Synchronized fun sifirla() { bekleyen?.cancel(); bekleyen = null; son = null }

    @Synchronized fun durdur() { sifirla(); kapsam = null }
}

enum class LinkPhase { IDLE, SEARCHING, CONNECTING, AWAIT_SAS, READY }

/** Kopma nedeni (arayuzde tek satir). */
enum class LinkReason { NONE, NOT_FOUND, LOST, REJECTED, KEY_CHANGED, PROTOCOL, SLEEPING, VERSION, MAC_ESKI }

/** Baglanti yolu: yerel ag (NSD), uzak adres (Tailscale) ya da bulut oda roleyi (bolum 17). */
enum class LinkVia { LOCAL, REMOTE, RELAY }

/** Arayuzun ve bildirimin gordugu bagli Mac durumu. */
data class LinkState(
    val phase: LinkPhase = LinkPhase.IDLE,
    val macName: String? = null,
    val sas: String? = null,
    /** Mac'ten gelen son olcum ve alinma zamani (epoch ms). */
    val macSnap: Snapshot? = null,
    val macSnapAt: Long = 0L,
    val reason: LinkReason = LinkReason.NONE,
    /** Mac'ten gelen son mac.state; kopunca korunur (uykuya gidis bilgisi icin). */
    val macState: PeerMessage.MacState? = null,
    val via: LinkVia = LinkVia.LOCAL,
    /** Mac'ten son mesajin alindigi an (epoch ms): "son gorulme". */
    val lastSeenAt: Long = 0L,
    /** Son 5 ping-pong olcumunun ortancasi (ms); olcum yoksa null. */
    val rttMs: Int? = null,
    /** Surum uyumsuzlugunda karsinin protokol surumu (reason = VERSION). */
    val peerVersion: Int? = null,
    /** Es Mac'in cihazId'si ve adresi (hello'dan); LocalSend cift avatar filtresi icin. */
    val peerId: String? = null,
    val peerHost: String? = null,
)

/** Baglanilacak Mac secimi (JVM testli). */
object MacSecimKurali {
    /**
     * Kullanicinin sectigi (`pref`) Mac once; pinliyse yalniz pinli Mac. Pin yokken ilk bulunan Mac'e yalniz `pinsizOtomatik`
     * aciksa baglanilir (kurulumda "Agdaki Mac'leri goster" secilmeden otomatik SAS yok).
     */
    fun sec(list: List<MacService>, pinId: String?, pref: String?, pinsizOtomatik: Boolean): MacService? {
        if (pref != null) list.firstOrNull { it.id == pref && (pinId == null || pinId == pref) }?.let { return it }
        return when {
            pinId != null -> list.firstOrNull { it.id == pinId }
            pinsizOtomatik -> list.firstOrNull()
            else -> null
        }
    }
}

/** Kopus nedeni: Mac uykuya gidiyordu dedikten sonra kopus (ya da bulunamama) "uykuda" sayilir. */
fun disconnectReason(base: LinkReason, macState: PeerMessage.MacState?): LinkReason =
    if ((base == LinkReason.LOST || base == LinkReason.NOT_FOUND) && macState?.uykuyaGidiyor == true) LinkReason.SLEEPING else base

/** `es`: komutu yanitlayan es. */
data class CmdOutcome(val eylem: String, val sonuc: String, val es: EsId)

/** Aktar veri baglantisi icin: oturumun kuruldugu Mac adresi ve oturum anahtar malzemesi (okm[0..64), bolum 13). */
class AktarLink(
    val host: InetAddress, val port: Int, val okm: ByteArray, val macName: String,
    /** Dolu ise oturum role uzerindedir: veri baglantisi her aktarimda ayri bir role misafir soketiyle (bolum 17.4) acilir. */
    val relayWs: String? = null,
)

/** Tum baglantilarin ortak olay akislari; her olay kaynak esini tasir. */
class EsAkislari {
    val results = MutableSharedFlow<CmdOutcome>(extraBufferCapacity = 8)
    val aktar = MutableSharedFlow<EsMesaj<PeerMessage>>(extraBufferCapacity = 64)
    val dalga3 = MutableSharedFlow<EsMesaj<Dalga3Message>>(extraBufferCapacity = 16)
    val dalga3b = MutableSharedFlow<EsMesaj<Dalga3bMessage>>(extraBufferCapacity = 64)
    val hatalar = MutableSharedFlow<EsMesaj<PeerMessage.Err>>(extraBufferCapacity = 16)
    /** Istek kimlikleri es'ler arasinda da benzersiz. */
    val istekNo = AtomicLong(1)
}

/**
 * Tek esle tek baglanti: aramak, baglanmak, oturumu tutmak, kopunca geri cekilmeyle yeniden denemek.
 * PeerSession tek iplik kullanimli oldugu icin tum erisim `lock` altindadir; yazma ayri kanaldan sirayla yapilir.
 */
class EsBaglantisi(
    private val store: EsDeposu,
    private val discovery: EsKesif,
    private val tasima: EsTasima,
    private val akislar: EsAkislari,
    private val ownName: String,
    private val ownModel: String,
    private val appVersion: String,
    private val statsProvider: () -> Snapshot?,
    private val host: PhoneHost? = null,
    private val relay: RelaySupport? = null,
    private val gunluk: (String, Throwable?) -> Unit = { _, _ -> },
    private val platform: String = "android",
) {
    private val _state = MutableStateFlow(LinkState())
    val state: StateFlow<LinkState> = _state.asStateFlow()

    /** Mac'in bizden istedigi stats araligi (sn); varsayilan 10. */
    private val _peerInterval = MutableStateFlow(10)
    val peerInterval: StateFlow<Int> = _peerInterval.asStateFlow()

    private val lock = Any()
    private var session: PeerSession? = null
    private var writer: Channel<ByteArray>? = null
    private var transport: FrameTransport? = null
    private var job: Job? = null
    private var desiredSub = 10
    private val rtt = RttTracker()
    private var versionPeer: Int? = null
    private var localClose: CloseReason? = null
    @Volatile private var readyReached = false
    @Volatile private var connScope: CoroutineScope? = null
    private val _ai = MutableStateFlow<List<AiProvider>>(emptyList())
    /** Mac'ten gelen son ai.state saglayicilari; baglanti kopunca temizlenir. */
    val ai: StateFlow<List<AiProvider>> = _ai.asStateFlow()
    private val _aiAt = MutableStateFlow(0L)
    /** Her ai.state alininca artan sayac (icerik ayniysa da); yenileme gostergesini kapatir. */
    val aiAt: StateFlow<Long> = _aiAt.asStateFlow()
    private val _kumandaIzin = MutableStateFlow<Boolean?>(null)
    /** Bolum 22.3 `kumanda.durum`: Mac'te Erisilebilirlik izni (null = bilinmiyor). */
    val kumandaIzin: StateFlow<Boolean?> = _kumandaIzin.asStateFlow()
    @Volatile private var _aktarLink: AktarLink? = null
    /** Oturum hazirsa Aktar veri baglantisi bilgisi; degilse null. */
    val aktarLink: AktarLink? get() = if (_state.value.phase == LinkPhase.READY) _aktarLink else null
    /** Hazir (ya da kurulmakta olan) oturumun esi; el sikisma bitmeden null. */
    @Volatile private var es: EsId? = null
    val hazirEs: EsId? get() = if (_state.value.phase == LinkPhase.READY) es else null
    private val kick = AtomicBoolean(false)
    @Volatile private var preferredId: String? = null
    @Volatile private var lastBad = false
    @Volatile private var backoffRef: ReconnectBackoff? = null

    private val _qr = MutableStateFlow<QrEslesDurum>(QrEslesDurum.Bosta)
    /** Bolum 24: QR eslesme ilerlemesi (arayuz). */
    val qrDurum: StateFlow<QrEslesDurum> = _qr.asStateFlow()
    @Volatile private var qrIstek: EslesQr? = null
    @Volatile private var qrAktif = false
    @Volatile private var sonKapanis: CloseReason? = null
    @Volatile private var sonFaz: PeerSession.Phase? = null

    /** QR'dan eslesme: mevcut baglanti kapanir, dongu QR adreslerine paralel baglanir (bolum 24.2). */
    fun qrEsles(qr: EslesQr) {
        qrIstek = qr
        _qr.value = QrEslesDurum.Baglaniyor(qr.ad)
        closeSocket()
        kick.set(true)
    }

    /** Sonuc gosterildi / kullanici vazgecti: durum bosa doner (suren deneme kendi sonucunu yazmaz). */
    fun qrSifirla() {
        qrIstek = null
        if (!qrAktif) _qr.value = QrEslesDurum.Bosta
    }

    /** "Yeniden ara": geri cekilme sifirlanir, kesif bastan, hemen denenir. */
    fun rescan() {
        backoffRef?.reset()
        lastBad = false
        kick.set(true)
        if (_state.value.phase != LinkPhase.READY) discovery.restart()
    }

    /** Listeden bir Mac'e hemen baglan (pinliyse yalniz pinli Mac). */
    fun connectTo(id: String) {
        preferredId = id
        kick.set(true)
    }

    fun start(scope: CoroutineScope) {
        if (job != null) return
        job = scope.launch(Dispatchers.IO) { loop() }
    }

    fun stop() {
        job?.cancel(); job = null
        closeSocket()
        _ai.value = emptyList()
        _state.value = LinkState()
    }

    /** Eslesme depodan silindikten sonra: baglanti kapanir, dongu yeniden aramaya baslar. */
    fun unutuldu() {
        pinsizOtomatik = false      // kurulum yeniden acilir; kullanici secmeden pinsiz baglanti yok
        closeSocket()
        _ai.value = emptyList()
        _state.update { it.copy(macSnap = null, macSnapAt = 0L, macState = null) }
    }

    fun confirmSas(accepted: Boolean) = withSession { it.confirmSas(accepted) }

    /** Ekran durumuna gore Mac'ten istenen stats araligi (1..60 sn). */
    fun requestSub(seconds: Int) {
        desiredSub = seconds.coerceIn(1, 60)
        withSession { if (it.phase == PeerSession.Phase.READY) it.send(PeerMessage.Sub(desiredSub)) else emptyList() }
    }

    fun sendStats(snap: Snapshot) = withSession { it.send(PeerMessage.Stats(snap)) }

    fun sendCmd(eylem: String) = withSession { it.send(PeerMessage.Cmd(eylem, akislar.istekNo.getAndIncrement())) }

    /** Hazir oturum `hedef` esinse mesaji yollar; degilse atilir. */
    fun send(hedef: EsId, m: PeerMessage) = withSession { if (it.phase == PeerSession.Phase.READY && es == hedef) it.send(m) else emptyList() }

    private fun sendPing() = withSession { it.send(PeerMessage.Ping(rtt.onSent(System.nanoTime()))) }

    private fun withSession(block: (PeerSession) -> List<PeerEvent>) {
        synchronized(lock) {
            val s = session ?: return
            handle(block(s))?.let { localClose = it }
            if (localClose != null) {
                writer?.close()   // yazici kuyrugu bosalinca soket kapanir
                try { transport?.close() } catch (_: Exception) { }
            }
        }
    }

    private fun closeSocket() {
        synchronized(lock) {
            writer?.close(); writer = null
            try { transport?.close() } catch (_: Exception) { }
            transport = null
            session = null
            _aktarLink = null
            es = null
        }
    }

    /**
     * Pinsiz (eslesmemis) ilk bulunan Mac'e kendiliginden baglanma izni. Varsayilan KAPALI: kurulum ekrani acikken ve kullanici
     * "Agdaki Mac'leri goster"i secmeden pinsiz baglanti / SAS penceresi yok. Kurulum ekrani ayarlar (`pinsizOtomatikAyarla`).
     */
    @Volatile private var pinsizOtomatik = false

    fun pinsizOtomatikAyarla(acik: Boolean) {
        pinsizOtomatik = acik
        if (acik) kick.set(true)
    }

    private fun pick(list: List<MacService>): MacService? =
        MacSecimKurali.sec(list, store.eslesen?.id, preferredId, pinsizOtomatik)

    private suspend fun loop() {
        val backoff = ReconnectBackoff()
        backoffRef = backoff
        val scope = CoroutineScope(currentCoroutineContext())
        val secim = relay?.let { UzakSecim(it.now) }
        var tailFailed = false
        while (scope.isActive) {
            val bekleyenQr = qrIstek
            if (bekleyenQr != null) { runQr(bekleyenQr, backoff); continue }
            _state.update { it.copy(phase = LinkPhase.SEARCHING, sas = null) }
            _ai.value = emptyList()
            val wait = backoff.next()
            injectLastAddress()
            switchedLocal = false
            var relayChosen = false
            var target = pick(discovery.found.value)
            if (target == null) {
                val w = waitForTarget(wait, secim)
                target = w.first; relayChosen = w.second
                if (qrIstek != null) continue
            }
            var via = LinkVia.LOCAL
            var conn = target
            if (conn == null) {
                if (!tailFailed) remoteTarget()?.let { conn = it; via = LinkVia.REMOTE }
                if (conn == null && relayChosen) relayTarget()?.let { conn = it; via = LinkVia.RELAY }
            }
            if (conn == null) {
                gunluk("Mac bulunamadi, kesif yeniden", null)
                _state.update { it.copy(reason = disconnectReason(LinkReason.NOT_FOUND, it.macState)) }
                discovery.restart()
                continue
            }
            val chosen: MacService = conn
            if (preferredId == chosen.id) preferredId = null
            _state.update { it.copy(phase = LinkPhase.CONNECTING, macName = chosen.name, via = via) }
            gunluk("baglaniyor ($via)", null)
            readyReached = false
            var reason = runConnection(chosen, backoff, via, secim)
            if (via == LinkVia.REMOTE) tailFailed = !readyReached
            if (via != LinkVia.LOCAL && !readyReached && reason == LinkReason.LOST) reason = LinkReason.NOT_FOUND
            gunluk("koptu: $reason", null)
            _ai.value = emptyList()
            _state.update { it.copy(phase = LinkPhase.SEARCHING, sas = null, reason = disconnectReason(reason, it.macState), rttMs = null, peerVersion = if (reason == LinkReason.VERSION) versionPeer else null) }
            // Mac yeniden baslayinca port degisir; NSD eski cozumu "guncelleme" olarak bildirir ve
            // onServiceFound tekrar gelmez. Her kopuşta kesfi bastan baslat ki bayat adres kullanilmasin.
            discovery.restart()
            // Uzak oturum yerel kesif pinli Mac'i bulunca kapatildi: bekleme yok, hemen yerele baglan.
            if (switchedLocal) { backoff.reset(); continue }
            if (!readyReached && reason == LinkReason.LOST) {
                // Bayat adres: bu kaydi at (gercek kesif yeniden ekler); son adres basariz ise bir sonraki turda denenmez.
                discovery.forget(chosen.id)
                if (chosen.source == MacSource.LAST) { lastBad = true; continue }
            }
            // Surum uyumsuzlugu hizli yeniden deneme dongusune girmez: en uzun geri cekilme.
            if (reason == LinkReason.VERSION || reason == LinkReason.MAC_ESKI) delay(backoff.longest()) else sleepOrKick(wait)
        }
    }

    /** QR akisi: adreslere paralel 1,5 sn baglanti, ilk tutan soketle el sikisma + kanit (bolum 24.2). */
    private suspend fun runQr(qr: EslesQr, backoff: ReconnectBackoff) {
        qrIstek = null
        qrAktif = true
        try {
            _qr.value = QrEslesDurum.Baglaniyor(qr.ad)
            _state.update { it.copy(phase = LinkPhase.CONNECTING, macName = qr.ad, via = LinkVia.LOCAL, sas = null) }
            val hit = paralelBaglan(qr.adresler, 1_500)
            if (hit == null) {
                gunluk("QR: adreslerin hicbiri tutmadi", null)
                _qr.value = QrEslesDurum.Hata(QrEslesHata.AYNI_AG_DEGIL)
                return
            }
            val (sock, adr) = hit
            val target = MacService("qr", qr.id, qr.ad, sock.inetAddress, adr.port)
            readyReached = false
            sonKapanis = null
            sonFaz = null
            val reason = runConnection(target, backoff, LinkVia.LOCAL, null, sock, qr)
            if (!readyReached) {
                _qr.value = QrEslesDurum.Hata(qrEslesHatasi(sonKapanis, sonFaz))
                _state.update { it.copy(phase = LinkPhase.SEARCHING, reason = if (reason == LinkReason.VERSION) reason else LinkReason.NONE) }
            }
            discovery.restart()
        } finally {
            qrAktif = false
        }
    }

    private suspend fun paralelBaglan(list: List<QrAdres>, ms: Int): Pair<Socket, QrAdres>? = coroutineScope {
        val kazanan = CompletableDeferred<Pair<Socket, QrAdres>?>()
        val isler = list.map { a ->
            launch(Dispatchers.IO) {
                val s = Socket()
                try {
                    s.tcpNoDelay = true
                    s.keepAlive = true
                    s.connect(InetSocketAddress(a.host, a.port), ms)
                    if (!kazanan.complete(s to a)) s.close()
                } catch (_: Exception) {
                    try { s.close() } catch (_: Exception) { }
                }
            }
        }
        launch { isler.joinAll(); kazanan.complete(null) }
        val r = kazanan.await()
        coroutineContext.cancelChildren()
        r
    }

    /** Pinli Mac'in son basarili adresi listeye girer; baglanti ilk onu (1,5 sn zaman asimiyla) dener. */
    private fun injectLastAddress() {
        val last = store.lastMac ?: return
        val pin = store.eslesen ?: return
        if (lastBad || pin.id != last.id) return
        try { discovery.injectLast(last.id, pin.name, InetAddress.getByName(last.host), last.port) } catch (_: Exception) { }
    }

    /** Hedef bulunana, `ms` dolana ya da kick (yeniden ara / ag degisti / listeden secim) gelene dek bekler. */
    private suspend fun waitForTarget(ms: Long, secim: UzakSecim? = null): Pair<MacService?, Boolean> {
        val r = relay
        val uzakMumkun = secim != null && r != null && r.enabled() && store.eslesen != null
        val end = System.nanoTime() + UzakSecim.beklemeMs(ms, uzakMumkun) * 1_000_000
        kick.set(false)
        secim?.aramaBasladi()
        while (System.nanoTime() < end) {
            if (qrIstek != null) return null to false
            pick(discovery.found.value)?.let { return it to false }
            if (kick.getAndSet(false)) return pick(discovery.found.value) to false
            if (uzakMumkun && secim != null && r != null) {
                val yol = secim.karar(yerelPinliVar(), r.network.hasWifi(), r.network.hasNetwork(), r.enabled(), store.eslesen != null)
                if (yol == UzakYol.UZAK) return null to true
            }
            delay(200)
        }
        return null to false
    }

    /** Gercek kesif (NSD / UDP / hotspot; "son adres" degil) pinli Mac'i gordu mu. */
    private fun yerelPinliVar(): Boolean {
        val pin = store.eslesen ?: return false
        return discovery.found.value.any { it.id == pin.id && it.source != MacSource.LAST }
    }

    /** Pin ve ortak sir ile oda kimligi turetilir (bolum 17.2); pinsizse uzak denenmez. */
    private suspend fun relayTarget(): MacService? {
        val r = relay ?: return null
        val pin = store.eslesen ?: return null
        if (!r.enabled()) return null
        return withContext(Dispatchers.IO) {
            try {
                val ident = store.identity()
                val ortak = P256.ecdh(ident.privateKey, P256.publicFromX963(pin.pub))
                val k = UzakOda.kimlik(ortak, pin.pub, ident.publicBytes)
                val url = UzakOda.misafirWs(r.site(), k.odaId) ?: return@withContext null
                curRelayUrl = url
                MacService("relay", pin.id, pin.name, InetAddress.getLoopbackAddress(), 0)
            } catch (e: Exception) { gunluk("uzak oda turetilemedi", e); null }
        }
    }

    private suspend fun sleepOrKick(ms: Long) {
        val end = System.nanoTime() + ms * 1_000_000
        while (System.nanoTime() < end) {
            if (kick.getAndSet(false)) return
            delay(100)
        }
    }

    /** Pin varsa ve uzak adres yazilmissa uzak hedef (cozumleme IO'da). Pinsiz uzak adres denenmez. */
    private suspend fun remoteTarget(): MacService? {
        val pin = store.eslesen ?: return null
        val addr = RemoteAddress.parse(store.remoteAddress) ?: return null
        return withContext(Dispatchers.IO) {
            try {
                MacService("remote", pin.id, pin.name, InetAddress.getByName(addr.host), addr.port)
            } catch (_: Exception) { null }
        }
    }

    private suspend fun runConnection(
        target: MacService, backoff: ReconnectBackoff, via: LinkVia, secim: UzakSecim?,
        pre: Socket? = null, qr: EslesQr? = null,
    ): LinkReason {
        localClose = null
        kick.set(false)
        versionPeer = null
        rtt.reset()
        var tr: FrameTransport? = null
        val wr = Channel<ByteArray>(Channel.UNLIMITED)
        val scope = CoroutineScope(currentCoroutineContext())
        connScope = scope
        var writerJob: Job? = null
        var pingJob: Job? = null
        var watchJob: Job? = null
        curRelayUrl = if (via == LinkVia.RELAY) curRelayUrl else null
        try {
            tr = when {
                pre != null -> TcpTransport(pre)
                // Role misafir soketi (bolum 17.4): host-var gelene dek bloklar; Mac cevrimdisiysa IOException.
                via == LinkVia.RELAY -> tasima.role(curRelayUrl ?: throw java.io.IOException("role adresi yok"))
                else -> tasima.tcp(target.host, target.port, if (target.source == MacSource.LAST) 1_500 else 5_000)
            }
            val sock: FrameTransport = tr!!
            sock.setReadTimeout(timeoutFor(PeerSession.Phase.HANDSHAKE))
            val ident = store.identity()
            val nonce = ByteArray(16).also { SecureRandom().nextBytes(it) }
            val hello = PeerMessage.Hello(ownName, appVersion, 1, store.deviceId, platform, ownModel)
            val sess = PeerSession(
                PeerRole.TELEFON, ident.privateKey, ident.publicBytes, ownName,
                if (qr != null) null else store.eslesen?.pub, nonce, hello, qr?.let { QrBaglam(it.pk, it.jeton) },
            )
            synchronized(lock) { transport = sock; session = sess; writer = wr; curTarget = target; curBackoff = backoff }
            // Uzak oturum surerken yerel kesif pinli Mac'i bulursa uzak kapatilir (bolum 17.3: yerel tercih edilir).
            if (via == LinkVia.RELAY && secim != null) watchJob = scope.launch {
                while (true) {
                    delay(500)
                    if (secim.yerelGec(true, yerelPinliVar())) {
                        gunluk("yerel Mac bulundu, uzak kapatiliyor", null)
                        switchedLocal = true
                        closeSocket()
                        break
                    }
                }
            }
            writerJob = scope.launch(Dispatchers.IO) {
                try {
                    val out = sock.output
                    for (b in wr) { out.write(b); out.flush() }
                } catch (_: Exception) { try { sock.close() } catch (_: Exception) { } }
            }
            // Ping 15 sn'de bir; karsidan 45 sn hicbir sey gelmezse okuma zaman asimina duser.
            pingJob = scope.launch {
                while (true) { delay(15_000); sendPing() }
            }
            var closed: CloseReason? = null
            synchronized(lock) { closed = handle(sess.start()) }
            val input = sock.input
            val buf = ByteArray(16 * 1024)
            while (scope.isActive && closed == null) {
                val n = try { input.read(buf) } catch (e: java.net.SocketTimeoutException) { return reasonOf(localClose) }
                if (n < 0) return reasonOf(localClose)
                val chunk = buf.copyOf(n)
                synchronized(lock) {
                    val prev = sess.phase
                    closed = handle(sess.receive(chunk))
                    sonFaz = if (sess.phase == PeerSession.Phase.CLOSED) prev else sess.phase
                    if (sess.phase != prev) sock.setReadTimeout(timeoutFor(sess.phase))
                }
            }
            return reasonOf(closed)
        } catch (e: Exception) {
            gunluk("baglanti hatasi", e)
            return reasonOf(localClose)
        } finally {
            connScope = null
            pingJob?.cancel()
            writerJob?.cancel()
            watchJob?.cancel()
            closeSocket()
            try { tr?.close() } catch (_: Exception) { }
        }
    }

    private fun reasonOf(c: CloseReason?): LinkReason = when (c) {
        CloseReason.SAS_REJECTED -> LinkReason.REJECTED
        CloseReason.KEY_CHANGED -> LinkReason.KEY_CHANGED
        CloseReason.VERSION -> LinkReason.VERSION
        CloseReason.MAC_ESKI -> LinkReason.MAC_ESKI
        CloseReason.PROTOCOL, CloseReason.ROLE, CloseReason.CRYPTO -> LinkReason.PROTOCOL
        else -> LinkReason.LOST
    }

    private fun timeoutFor(p: PeerSession.Phase) = when (p) {
        PeerSession.Phase.HANDSHAKE -> 10_000
        PeerSession.Phase.AWAIT_SAS -> 60_000
        PeerSession.Phase.AWAIT_QR -> 15_000
        else -> 45_000
    }

    private var curTarget: MacService? = null
    @Volatile private var curRelayUrl: String? = null
    @Volatile private var switchedLocal = false
    private var curBackoff: ReconnectBackoff? = null

    /** `lock` altinda cagrilir. */
    private fun handle(events: List<PeerEvent>): CloseReason? {
        var closed: CloseReason? = null
        var ready = false
        for (e in events) when (e) {
            is PeerEvent.Send -> writer?.trySend(e.bytes)
            is PeerEvent.SasRequired -> _state.update { it.copy(phase = LinkPhase.AWAIT_SAS, sas = e.code) }
            is PeerEvent.Paired -> store.pin(PinnedMac(curTarget?.id ?: "", e.peerName, e.peerPub))
            is PeerEvent.Ready -> {
                ready = true
                readyReached = true
                curBackoff?.reset()
                lastBad = false
                curTarget?.takeIf { it.serviceName != "remote" && it.serviceName != "relay" }?.let { store.lastMac = SonAdres(it.id, it.host.hostAddress ?: "", it.port) }
                store.lastConnected = System.currentTimeMillis()
                es = session?.peerKey?.let(EsId::of)
                val km = session?.sessionKeyMaterial
                val tgt = curTarget
                _aktarLink = if (km != null && tgt != null) AktarLink(tgt.host, tgt.port, km, session?.peerName.orEmpty(), curRelayUrl) else null
                _kumandaIzin.value = null    // yeni oturum (yerel / uzak) kendi kumanda.durum'unu yollar
                _state.update { it.copy(phase = LinkPhase.READY, sas = null, reason = LinkReason.NONE, macState = null, lastSeenAt = System.currentTimeMillis()) }
                if (qrAktif) _qr.value = QrEslesDurum.Basarili(session?.peerName?.takeIf { it.isNotBlank() } ?: tgt?.name ?: "Mac")
            }
            is PeerEvent.Received -> onMessage(e.message)
            is PeerEvent.Closed -> {
                closed = e.reason
                sonKapanis = e.reason
                if (e.reason == CloseReason.VERSION) versionPeer = session?.peerVersion
                gunluk("oturum kapandi: ${e.reason}", null)
            }
        }
        if (ready) {
            // Sira: hello (oturum yolladi), sub, hemen bir stats.
            val s = session
            if (s != null) {
                emit(s.send(PeerMessage.Sub(desiredSub)))
                emit(s.send(PeerMessage.Ping(rtt.onSent(System.nanoTime()))))
                statsProvider()?.let { emit(s.send(PeerMessage.Stats(it))) }
                pushPhoneState()
            }
        }
        return closed
    }

    /** Oturum kurulunca: perm.state, call.state (bosta degilse), bildirimler aciksa notif.list. Kilit disinda (IO'da) hazirlanir. */
    private fun pushPhoneState() {
        val h = host ?: return
        val sc = connScope ?: return
        val hedef = es ?: return
        sc.launch(Dispatchers.IO) {
            try {
                h.onSessionStart(hedef)
                send(hedef, h.permState(hedef))
                h.callState(hedef).takeIf { it.durum != "bosta" }?.let { send(hedef, it) }
                h.notifList(hedef)?.let { send(hedef, PeerMessage.NotifList(it)) }
            } catch (e: Exception) {
                gunluk("telefon durumu yollanamadi", e)
            }
        }
    }

    /** mac->tel telefon istegi: kilit disinda islenir, yanitlar yalniz isteyen ese gider (izin yoksa host `izin_yok` doner). */
    private fun dispatchToHost(m: PeerMessage) {
        val h = host
        val sc = connScope
        val isteyen = es
        if (h == null || sc == null || isteyen == null) { session?.let { emit(it.send(PeerMessage.Err("bilinmeyen_tip", "telefon", m.id))) }; return }
        sc.launch(Dispatchers.IO) {
            val replies = try { h.handle(isteyen, m) } catch (e: Exception) {
                gunluk("telefon istegi hatasi", e)
                listOf(PeerMessage.Err("hata", t("İşlem yapılamadı"), m.id))
            }
            for (r in replies) send(isteyen, r)
        }
    }

    private fun emit(events: List<PeerEvent>) {
        for (ev in events) if (ev is PeerEvent.Send) writer?.trySend(ev.bytes)
    }

    private fun onMessage(m: PeerMessage) {
        val s = session ?: return
        val kaynak = es ?: return
        _state.update { it.copy(lastSeenAt = System.currentTimeMillis()) }
        when (m) {
            is PeerMessage.MacState -> _state.update { it.copy(macState = m) }
            is PeerMessage.Hello -> {
                store.cihazIdSabitle(kaynak.bayt(), m.cihazId)
                _state.update { it.copy(macName = m.ad, peerId = m.cihazId, peerHost = curTarget?.host?.hostAddress) }
                if (m.protokol != 1) {
                    // hello.protokol da hs.v gibi karsilastirilir: uyumsuzsa oturum kapatilir.
                    versionPeer = m.protokol
                    localClose = CloseReason.VERSION
                    writer?.close()
                    try { transport?.close() } catch (_: Exception) { }
                }
            }
            is PeerMessage.Ping -> emit(s.send(PeerMessage.Pong(m.id)))
            is PeerMessage.Stats -> _state.update { it.copy(macSnap = m.snap, macSnapAt = System.currentTimeMillis()) }
            is PeerMessage.Sub -> _peerInterval.value = m.aralikSn.coerceIn(1, 60)
            is PeerMessage.CmdResult -> akislar.results.tryEmit(CmdOutcome(m.eylem, m.sonuc, kaynak))
            is PeerMessage.Cmd -> emit(s.send(PeerMessage.Err("bilinmeyen_tip", "cmd", m.id)))
            is PeerMessage.Unknown -> emit(s.send(PeerMessage.Err("bilinmeyen_tip", m.type, m.id)))
            is PeerMessage.Pong -> rtt.onPong(m.id, System.nanoTime())?.let { ms -> _state.update { it.copy(rttMs = ms) } }
            is PeerMessage.Err -> akislar.hatalar.tryEmit(EsMesaj(kaynak, m))
            is PeerMessage.CallAnswer, is PeerMessage.CallReject, is PeerMessage.CallHangup, is PeerMessage.CallDial,
            is PeerMessage.ContactsSync, is PeerMessage.CallLogSync,
            is PeerMessage.NotifDismiss, is PeerMessage.NotifClear, is PeerMessage.NotifReply -> dispatchToHost(m)
            // Telefondan Mac'e giden tipler: Mac yollamaz, yok sayilir.
            is PeerMessage.PermState, is PeerMessage.CallState, is PeerMessage.ContactsPage, is PeerMessage.ContactsChanged,
            is PeerMessage.CallLogPage, is PeerMessage.CallLogChanged, is PeerMessage.NotifList, is PeerMessage.NotifPosted,
            is PeerMessage.NotifRemoved, is PeerMessage.NotifResult -> {}
            is PeerMessage.AiState -> { _ai.value = m.saglayicilar; _aiAt.update { it + 1 } }
            is PeerMessage.AiSync -> {}   // tel->mac yonu; Mac yollamaz
            is PeerMessage.AktarTeklif, is PeerMessage.AktarYanit, is PeerMessage.AktarIptal, is PeerMessage.AktarBitti -> akislar.aktar.tryEmit(EsMesaj(kaynak, m))
            // Bolum 18: pano, link, telefonu bul, medya komutu ve Mac medya durumu (18.7) telefon ozelligi yoneticisine gider.
            is PeerMessage.Pano, is PeerMessage.LinkAc, is PeerMessage.Bul, is PeerMessage.BulDur, is PeerMessage.MedyaKomut, is PeerMessage.MedyaDurum -> dispatchToHost(m)
            // Bolum 19: dosyalar, SMS (mac->tel istekleri telefon yoneticisine); yedek.durum, sayfalar, sms.gelen/sonuc tel->mac yonudur.
            is DosyaListe, is DosyaIste, is DosyaKucuk, is SmsKonusmalar, is SmsMesajlar, is SmsGonder, is TelCmd -> dispatchToHost(m)
            is DosyaSayfa, is YedekDurum, is SmsKonusmaSayfa, is SmsMesajSayfa, is SmsGelen, is SmsSonuc, is TelCmdResult, is TelState -> {}
            // Bolum 22: kamera ve tarama istekleri Dalga3 yoneticisine; kumanda.durum arayuze; tel->mac tipleri yok sayilir.
            is KameraAc, is KameraAyar, is KameraKapat, is KameraFoto, is TaraIste -> akislar.dalga3.tryEmit(EsMesaj(kaynak, m as Dalga3Message))
            is KumandaDurum -> _kumandaIzin.value = m.izin
            is KameraDurum, is KumandaFare, is KumandaTik, is KumandaKaydir, is KumandaKlavye, is KumandaMutlak -> {}
            // Bolum 23: konum.iste telefon yoneticisine; Mac bildirimi, dosya sayfasi/kucuk resim, ekran goruntusu arayuz akisina.
            is KonumIste -> dispatchToHost(m)
            is MacNotif, is MacDosyaSayfa, is MacDosyaKucuk, is MacDosyaOnizleme, is EkranGoruntu -> akislar.dalga3b.tryEmit(EsMesaj(kaynak, m as Dalga3bMessage))
            is MacDosyaListe, is MacDosyaIste, is MacDosyaOnizle, is EkranIste, is Konum -> {}
            // Bolum 24: esles.* yalniz el sikisma asamasinda (PeerSession) anlamli; hazir oturumda yok sayilir.
            is EslesMessage -> {}
        }
    }
}
