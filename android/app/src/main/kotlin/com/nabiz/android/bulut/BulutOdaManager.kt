package com.nabiz.android.bulut

import com.nabiz.android.dil.t
import android.content.Context
import android.net.Uri
import com.nabiz.android.aktar.AktarFiles
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.aktar.AktarKaynak
import com.nabiz.android.aktar.AktarNotifier
import com.nabiz.android.aktar.AktarService
import com.nabiz.android.aktar.AutoAccept
import com.nabiz.android.aktar.AndroidAktarStorage
import com.nabiz.android.aktar.SpeedMeter
import com.nabiz.android.aktar.TransferDir
import com.nabiz.android.aktar.TransferInfo
import com.nabiz.android.aktar.TransferStatus
import com.nabiz.android.peer.AktarFile
import com.nabiz.android.peer.AktarSpace
import com.nabiz.android.peer.ReconnectBackoff
import com.nabiz.android.peer.RelayHttp
import com.nabiz.android.peer.UzakSettings
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.util.concurrent.ConcurrentHashMap

enum class BulutOdaFaz { KAPALI, BAGLANIYOR, HAZIR }

/** Arayuzdeki tarayici satiri. `sunulan`: telefondan bu tarayiciya sunulan dosya sayisi. */
data class WebIstemci(val cid: String, val ad: String, val glif: String, val izin: BulutOdaIzin, val bagli: Boolean, val sunulan: Int = 0)

data class BulutOdaDurum(val faz: BulutOdaFaz = BulutOdaFaz.KAPALI, val adres: String? = null, val istemciler: List<WebIstemci> = emptyList())

/**
 * Telefon bulut oda host'u (bolum 16, Mac yokken uygulamasiz cihaz telefona baglansin): oda uretir, role WebSocket'ini surekli
 * acik tutar (30 sn ping, 1/2/5/10/30 sn geri cekilme), `BulutOdaHub` ile izin / teklif / aktarimi yurutur.
 * Teklifler ve izin sorulari mevcut Aktar listesine ve `AktarNotifier` bildirimlerine baglanir.
 */
class BulutOdaManager(
    private val ctx: Context,
    private val aktar: AktarManager,
    private val storage: AndroidAktarStorage,
    private val ayar: UzakSettings,
    private val adi: () -> String,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _durum = MutableStateFlow(BulutOdaDurum())
    val durum: StateFlow<BulutOdaDurum> = _durum.asStateFlow()

    @Volatile private var hub: BulutOdaHub? = null
    @Volatile private var ws: WebSocket? = null
    private var job: Job? = null
    private val lock = Any()
    /** Gelen teklif aid'si -> tarayici cid'si. */
    private val gelen = ConcurrentHashMap<String, String>()
    /** Giden (telefon -> tarayici) dosyalar: fid -> bilgi. */
    private val sunulan = ConcurrentHashMap<Int, Pair<String, AktarFile>>()
    private val metre = ConcurrentHashMap<String, SpeedMeter>()
    private val sonUi = ConcurrentHashMap<String, Long>()

    val acik: Boolean get() = job != null

    fun baslat(): Unit = synchronized(lock) {
        if (job != null) return
        val oda = BulutOdaLink.yeniOdaId()
        val token = BulutOdaLink.yeniToken()
        val k = BulutOdaLink.rastgele(32)
        val site = ayar.site
        val url = BulutOdaLink.hostWs(site, oda) ?: return
        val protokol = BulutOdaLink.hostProtokol(token)
        val h = BulutOdaHub(
            k = k, telefonAdi = adi(), depo = storage,
            yerVar = { AktarSpace.enough(it, storage.freeBytes()) },
            // Izin verilmis tarayicidan gelen teklifler sormadan kabul edilir (izin zaten Aktar > Tarayicidan baglan'da verildi).
            otomatikKabul = { AutoAccept.karar(AktarKaynak.IZINLI_TARAYICI, macOto = false, yabanciOto = false) },
            onEvent = ::olay,
            gonder = { b -> ws?.send(b.toByteString()) },
            kuyruk = { ws?.queueSize() ?: 0L },
            unutKayit = { storage.forget(it) },
        )
        hub = h
        _durum.value = BulutOdaDurum(BulutOdaFaz.BAGLANIYOR, BulutOdaLink.sayfa(site, oda, k))
        job = scope.launch { dongu(h, url, protokol) }
    }

    fun durdur() {
        synchronized(lock) {
            job?.cancel(); job = null
            try { ws?.close(1000, null) } catch (_: Exception) { }
            ws = null
        }
        hub?.kapat()
        hub = null
        gelen.clear(); sunulan.clear(); metre.clear(); sonUi.clear()
        _durum.value = BulutOdaDurum()
    }

    // --- Role baglantisi --------------------------------------------------------------------------------------------

    private suspend fun dongu(h: BulutOdaHub, url: String, protokol: String) {
        val backoff = ReconnectBackoff()
        while (scope.isActive && hub === h) {
            val kapandi = CompletableDeferred<Unit>()
            val s = RelayHttp.client.newWebSocket(Request.Builder().url(url).header("Sec-WebSocket-Protocol", protokol).build(), object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    backoff.reset()
                    _durum.update { it.copy(faz = BulutOdaFaz.HAZIR) }
                }
                override fun onMessage(webSocket: WebSocket, text: String) { h.metin(text) }
                override fun onMessage(webSocket: WebSocket, bytes: ByteString) { h.ikili(bytes.toByteArray()) }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); kapandi.complete(Unit) }
                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { kapandi.complete(Unit) }
                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { kapandi.complete(Unit) }
            })
            ws = s
            val yardimci = scope.launch {
                var n = 0
                while (isActive) {
                    delay(100)
                    h.tik()
                    if (++n % 300 == 0) s.send("ping")
                    // Bagli misafir yokken 15 dk etkinlik olmazsa oturum kapanir.
                    if (h.sonKullanma < System.currentTimeMillis()) { durdur(); return@launch }
                }
            }
            kapandi.await()
            yardimci.cancel()
            h.koptu()
            if (hub !== h) return
            _durum.update { it.copy(faz = BulutOdaFaz.BAGLANIYOR, istemciler = it.istemciler.map { c -> c.copy(bagli = false) }) }
            delay(backoff.next())
        }
    }

    // --- Arayuz eylemleri -------------------------------------------------------------------------------------------

    fun izin(cid: String, ok: Boolean) {
        hub?.izin(cid, ok)
        _durum.update { d -> d.copy(istemciler = d.istemciler.map { if (it.cid == cid) it.copy(izin = if (ok) BulutOdaIzin.IZINLI else BulutOdaIzin.REDDEDILDI) else it }) }
        try { androidx.core.app.NotificationManagerCompat.from(ctx).cancel(AktarNotifier.webIzinId(cid)) } catch (_: SecurityException) { }
    }

    /** Tarayiciyi unutur (bagliysa kapatir); ayni tarayici tekrar gelirse izin yeniden sorulur. */
    fun unut(cid: String) {
        hub?.unut(cid)
        _durum.update { d -> d.copy(istemciler = d.istemciler.filterNot { it.cid == cid }) }
        sunulan.entries.removeIf { it.value.first == cid }
        try { androidx.core.app.NotificationManagerCompat.from(ctx).cancel(AktarNotifier.webIzinId(cid)) } catch (_: SecurityException) { }
    }

    /** Ayarlar > Tarayici cihazlari > "Tumunu unut". */
    fun unutHepsi() { _durum.value.istemciler.map { it.cid }.forEach { unut(it) } }

    /** Secilen uri'leri tarayiciya sunar (tarayicinin "Gelenler" listesinde gorunur). */
    fun sun(cid: String, uris: List<Uri>) {
        val h = hub ?: return
        scope.launch {
            val liste = ArrayList<BulutOdaDosya>()
            val metas = ArrayList<AktarFile>()
            for (u in uris) {
                val f = AktarFiles.describe(ctx, u, metas.size) ?: continue
                try { ctx.contentResolver.takePersistableUriPermission(u, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Exception) { }
                metas += f
                liste += BulutOdaDosya(f.ad, f.tur, f.boyut, f.degisme) { ctx.contentResolver.openInputStream(u) ?: throw java.io.IOException(t("dosya açılamadı")) }
            }
            if (liste.isEmpty()) return@launch
            val ids = h.sun(cid, liste)
            ids.forEachIndexed { i, fid -> sunulan[fid] = cid to metas[i].copy(fid = fid) }
            _durum.update { d -> d.copy(istemciler = d.istemciler.map { if (it.cid == cid) it.copy(sunulan = it.sunulan + ids.size) else it }) }
        }
    }

    // --- AktarManager devri (aid bize aitse) ------------------------------------------------------------------------

    fun owns(aid: String): Boolean = gelen.containsKey(aid) || aid.startsWith(GIDEN_ONEK)

    fun accept(aid: String) {
        hub?.karar(aid, true)
        aktar.extUpdate(aid) { it.copy(status = TransferStatus.CONNECTING, startedAt = System.currentTimeMillis()) }
    }

    fun reject(aid: String) {
        hub?.karar(aid, false)
        aktar.extEnd(aid, TransferStatus.REJECTED, null)
    }

    fun cancel(aid: String) {
        if (aid.startsWith(GIDEN_ONEK)) {
            val (cid, fid) = giden(aid) ?: return
            hub?.gonderIptal(cid, fid)
            aktar.extEnd(aid, TransferStatus.CANCELLED, null)
        } else {
            hub?.iptal(aid)
            aktar.extEnd(aid, TransferStatus.CANCELLED, null)
        }
    }

    private fun giden(aid: String): Pair<String, Int>? {
        val r = aid.removePrefix(GIDEN_ONEK)
        val i = r.lastIndexOf('-')
        if (i < 0) return null
        return r.substring(0, i) to (r.substring(i + 1).toIntOrNull() ?: return null)
    }

    // --- Hub olaylari -----------------------------------------------------------------------------------------------

    private fun ad(cid: String) = _durum.value.istemciler.firstOrNull { it.cid == cid }?.ad ?: t("Tarayıcı")

    private fun olay(e: BulutOdaOlay) {
        when (e) {
            is BulutOdaOlay.IstemciYeni -> {
                _durum.update { d -> d.copy(istemciler = d.istemciler.filterNot { it.cid == e.cid } + WebIstemci(e.cid, e.ad, e.glif, BulutOdaIzin.BEKLIYOR, true)) }
                if (!aktar.baloncukAktif()) {
                    try { androidx.core.app.NotificationManagerCompat.from(ctx).notify(AktarNotifier.webIzinId(e.cid), AktarNotifier.webIzin(ctx, e.cid, e.ad)) } catch (_: SecurityException) { }
                }
            }
            is BulutOdaOlay.IstemciGeri -> _durum.update { d -> d.copy(istemciler = d.istemciler.map { if (it.cid == e.cid) it.copy(bagli = true) else it }) }
            is BulutOdaOlay.IstemciGitti -> _durum.update { d -> d.copy(istemciler = d.istemciler.map { if (it.cid == e.cid) it.copy(bagli = false) else it }) }
            is BulutOdaOlay.Teklif -> {
                gelen[e.aid] = e.cid
                val glif = _durum.value.istemciler.firstOrNull { it.cid == e.cid }?.glif.orEmpty()
                // Otomatik kabulde hub teklifi hemen kabul eder; liste de "onay bekliyor" yerine baglaniyor gosterir.
                aktar.extAdd(TransferInfo(
                    e.aid, TransferDir.IN, ad(e.cid), e.dosyalar,
                    if (e.otomatik) TransferStatus.CONNECTING else TransferStatus.OFFERED,
                    startedAt = System.currentTimeMillis(), glif = glif,
                ))
                if (e.otomatik) AktarService.ensureRunning(ctx)
            }
            is BulutOdaOlay.Ilerleme -> {
                val simdi = System.nanoTime() / 1_000_000
                if (simdi - (sonUi[e.aid] ?: 0L) < 200) return
                sonUi[e.aid] = simdi
                val hiz = metre.getOrPut(e.aid) { SpeedMeter() }.update(simdi, e.bayt)
                aktar.extUpdate(e.aid) { if (it.running) it.copy(status = TransferStatus.ACTIVE, doneBytes = e.bayt, speedBps = hiz) else it }
            }
            is BulutOdaOlay.DosyaBitti -> aktar.extUpdate(e.aid) { it.copy(locations = it.locations + e.konum) }
            is BulutOdaOlay.TeklifBitti -> {
                gelen.remove(e.aid); metre.remove(e.aid); sonUi.remove(e.aid)
                if (e.hatali == 0) {
                    aktar.extUpdate(e.aid) { it.copy(doneBytes = it.totalBytes) }
                    aktar.extEnd(e.aid, TransferStatus.DONE, null)
                } else aktar.extEnd(e.aid, TransferStatus.FAILED, t("%1\$s dosya kaydedilemedi", e.hatali))
            }
            is BulutOdaOlay.GonderIlerleme -> {
                val aid = "$GIDEN_ONEK${e.cid}-${e.fid}"
                val meta = sunulan[e.fid]?.second ?: return
                if (aktar.extFind(aid) == null) {
                    aktar.extAdd(TransferInfo(aid, TransferDir.OUT, ad(e.cid), listOf(meta), TransferStatus.ACTIVE, startedAt = System.currentTimeMillis()))
                }
                val simdi = System.nanoTime() / 1_000_000
                val hiz = metre.getOrPut(aid) { SpeedMeter() }.update(simdi, e.bayt)
                aktar.extUpdate(aid) { if (it.running) it.copy(doneBytes = e.bayt, speedBps = hiz) else it }
            }
            is BulutOdaOlay.GonderBitti -> {
                val aid = "$GIDEN_ONEK${e.cid}-${e.fid}"
                if (aktar.extFind(aid) != null) {
                    aktar.extUpdate(aid) { it.copy(doneBytes = it.totalBytes) }
                    aktar.extEnd(aid, TransferStatus.DONE, null)
                }
                metre.remove(aid)
            }
            is BulutOdaOlay.Iptal -> {
                val aid = if (e.id.startsWith("send-")) GIDEN_ONEK + e.id.removePrefix("send-") else e.id
                gelen.remove(e.id)
                if (aktar.extFind(aid) != null) aktar.extEnd(aid, TransferStatus.CANCELLED, e.neden)
            }
            BulutOdaOlay.Bitti -> {}
        }
    }

    companion object {
        const val GIDEN_ONEK = "web-send-"
    }
}
