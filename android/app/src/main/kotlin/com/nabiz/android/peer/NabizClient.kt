package com.nabiz.android.peer

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow

/**
 * Telefon (istemci) tarafinin cephesi: tek kesif sahibi + es basina [EsBaglantisi]. Asama A'da es siniri 1: tek baglanti
 * (eslesme akisi da onun). Arayuz okumalari o baglantiyi gorur; gonderen her cagri hedef esi verir.
 */
class NabizClient(
    private val store: PeerStore,
    private val discovery: MacDiscovery,
    ownName: String,
    ownModel: String,
    appVersion: String,
    statsProvider: () -> Snapshot?,
    host: PhoneHost? = null,
    relay: RelaySupport? = null,
) : EsYolu {
    private val akislar = EsAkislari()
    private val yenileme = KesifYenileme({ discovery.restart() })
    private val kesif = object : EsKesif by discovery {
        override fun restart() = yenileme.iste()
    }
    private val tasima = object : EsTasima {
        override fun role(url: String): FrameTransport = RelayGuestTransport.open(url)
    }
    private val baglanti = EsBaglantisi(
        store, kesif, tasima, akislar, ownName, ownModel, appVersion, statsProvider, host, relay,
        gunluk = { m, e -> if (e == null) android.util.Log.i("NabizLink", m) else android.util.Log.w("NabizLink", m, e) },
    )
    private var basladi = false

    val state: StateFlow<LinkState> get() = baglanti.state
    /** Mac'in bizden istedigi stats araligi (sn). */
    val peerInterval: StateFlow<Int> get() = baglanti.peerInterval
    val ai: StateFlow<List<AiProvider>> get() = baglanti.ai
    val aiAt: StateFlow<Long> get() = baglanti.aiAt
    val kumandaIzin: StateFlow<Boolean?> get() = baglanti.kumandaIzin
    val qrDurum: StateFlow<QrEslesDurum> get() = baglanti.qrDurum
    /** Bulunan Mac'ler (NSD + UDP + son adres, id ile birlesik). */
    val found: StateFlow<List<MacService>> get() = discovery.found

    val results: SharedFlow<CmdOutcome> = akislar.results.asSharedFlow()
    /** Mac'ten gelen aktar.teklif / yanit / iptal / bitti (bolum 13). */
    val aktar: SharedFlow<EsMesaj<PeerMessage>> = akislar.aktar.asSharedFlow()
    /** Bolum 22: kamera / tarama istekleri. */
    val dalga3: SharedFlow<EsMesaj<Dalga3Message>> = akislar.dalga3.asSharedFlow()
    /** Bolum 23: bildirim, dosya sayfasi, kucuk resim, ekran goruntusu. */
    val dalga3b: SharedFlow<EsMesaj<Dalga3bMessage>> = akislar.dalga3b.asSharedFlow()
    /** `error` yanitlari (istek `id`siyle eslestirilir). */
    val hatalar: SharedFlow<EsMesaj<PeerMessage.Err>> = akislar.hatalar.asSharedFlow()

    /** Arayuzun secili hedefi: hazir oturumun esi (asama A'da tek). Cagiran islem aninda alir. */
    val hedef: EsId? get() = baglanti.hazirEs
    override val birincil: EsId? get() = store.pinned.value?.let { EsId.of(it.pub) }
    override fun hazirEsler(): List<EsId> = listOfNotNull(baglanti.hazirEs)
    override fun izinli(es: EsId, ozellik: String): Boolean = store.esIzinli(es, ozellik)
    override fun izinYaz(ozellik: String, acik: Boolean) = store.birincilIzinYaz(ozellik, acik)
    override fun gonder(es: EsId, m: PeerMessage) = send(es, m)
    fun send(es: EsId, m: PeerMessage) = baglanti.send(es, m)

    /** Es hazirsa Aktar veri baglantisi bilgisi; degilse null. */
    fun aktarLink(es: EsId): AktarLink? = if (baglanti.hazirEs == es) baglanti.aktarLink else null

    fun sendCmd(es: EsId, eylem: String) { if (baglanti.hazirEs == es) baglanti.sendCmd(eylem) }
    /** AI verisini yenilet (bolum 12). */
    fun aiSync(es: EsId, zorla: Boolean) = send(es, PeerMessage.AiSync(zorla))
    fun newRequestId(): Long = akislar.istekNo.getAndIncrement()

    /** Kendi durumumuz bagli her ese gider. */
    fun sendStats(snap: Snapshot) = baglanti.sendStats(snap)
    fun requestSub(seconds: Int) = baglanti.requestSub(seconds)

    fun confirmSas(accepted: Boolean) = baglanti.confirmSas(accepted)
    fun qrEsles(qr: EslesQr) = baglanti.qrEsles(qr)
    fun qrSifirla() = baglanti.qrSifirla()
    fun rescan() = baglanti.rescan()
    fun connectTo(id: String) = baglanti.connectTo(id)
    fun pinsizOtomatikAyarla(acik: Boolean) = baglanti.pinsizOtomatikAyarla(acik)

    fun start(scope: CoroutineScope) {
        if (basladi) return
        basladi = true
        yenileme.basla(scope)
        // Ag degisti: birlestirme beklenmez, kesif hemen yenilenir.
        discovery.onNetworkChanged = { yenileme.sifirla(); rescan() }
        discovery.start()
        baglanti.start(scope)
    }

    fun stop() {
        basladi = false
        yenileme.durdur()
        baglanti.stop()
        discovery.onNetworkChanged = null
        discovery.stop()
    }

    /** Eslesmeyi unut: pin silinir, baglanti kapanir. */
    fun unpair() {
        // Sira onemli: pin silinirken dongu pinsiz bir Mac'e baglanmasin.
        baglanti.pinsizOtomatikAyarla(false)
        store.unpin()
        baglanti.unutuldu()
    }
}
