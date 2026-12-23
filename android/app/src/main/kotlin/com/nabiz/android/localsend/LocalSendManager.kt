package com.nabiz.android.localsend

import com.nabiz.android.dil.t
import android.content.Context
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import com.nabiz.android.aktar.AktarFiles
import com.nabiz.android.aktar.AktarOriginal
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.aktar.AktarKaynak
import com.nabiz.android.aktar.AktarService
import com.nabiz.android.aktar.AutoAccept
import com.nabiz.android.aktar.AktarSettings
import com.nabiz.android.aktar.AndroidAktarStorage
import com.nabiz.android.aktar.SpeedMeter
import com.nabiz.android.aktar.TransferDir
import com.nabiz.android.aktar.TransferInfo
import com.nabiz.android.aktar.TransferStatus
import com.nabiz.android.peer.AktarFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * LocalSend uyumu: kesif + HTTPS/HTTP sunucu (alici) + istemci (gonderen). Aktarimlar `AktarManager` listesine
 * (ls = true) yazilir; bildirim, ilerleme ve kalicilik oradan gelir. Ayarlar'da kapaliyken UDP/TCP kapali.
 * Cihaz sertifikasi hazirsa `protocol:"https"` duyurulur (duz HTTP de ayni portta kabul edilir, "yalniz sifreli"
 * ayari kapaliyken); hazirlanamazsa `http`'ye dusulur ve `warning` dolar. Giden baglanti hedefin protokolunu kullanir.
 */
class LocalSendManager(
    private val ctx: Context,
    private val settings: AktarSettings,
    private val aktar: AktarManager,
    storage: AndroidAktarStorage,
    private val identityStore: LsIdentityStore,
    private val nabizId: () -> String = { "" },
    private val alias: () -> String,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val list = LsDeviceList("")
    private val _devices = MutableStateFlow<List<LsDevice>>(emptyList())
    val devices: StateFlow<List<LsDevice>> = _devices.asStateFlow()

    /** Dolu: https duyurulur ve TLS sunulur; null: http'ye dusulmus (ya da ag henuz acilmadi). */
    @Volatile private var identity: LsIdentity? = null
    private val _warning = MutableStateFlow<String?>(null)
    /** LocalSend arayuzunde gosterilecek uyari. */
    val warning: StateFlow<String?> = _warning.asStateFlow()

    private fun self(): LsInfo {
        val id = identity
        return LsInfo(
            alias = alias().ifBlank { "Android" }, fingerprint = id?.fingerprint ?: settings.lsFingerprint, deviceModel = Build.MODEL,
            deviceType = "mobile", port = LS_PORT, protocol = if (id != null) "https" else "http", download = false,
            nabizId = nabizId().ifBlank { null },
        )
    }

    private val pending = ConcurrentHashMap<String, CompletableFuture<Boolean>>()
    private val owned = ConcurrentHashMap<String, Any>()     // aid -> "in" | LsSendJob
    private val meters = ConcurrentHashMap<String, SpeedMeter>()
    private val lastUi = ConcurrentHashMap<String, Long>()

    private val events = object : LsReceiveEvents {
        override fun ask(sessionId: String, sender: LsInfo, senderIp: String, files: List<AktarFile>): Boolean {
            val fut = CompletableFuture<Boolean>()
            pending[sessionId] = fut
            owned[sessionId] = "in"
            aktar.extAdd(TransferInfo(
                sessionId, TransferDir.IN, sender.alias, files, TransferStatus.OFFERED, startedAt = System.currentTimeMillis(), ls = true,
                glif = if (sender.deviceType == "mobile") "telefon" else "",
            ))
            // Yabanci LocalSend cihazlari varsayilan onay ister; "Tanimadigim cihazlardan da sormadan al" aciksa sorulmaz.
            val auto = AutoAccept.karar(AktarKaynak.LOCALSEND, settings.autoAccept.value, settings.lsAutoStrangers.value)
            val ok = auto || try { fut.get(120, TimeUnit.SECONDS) } catch (_: Exception) { false }
            pending.remove(sessionId)
            if (ok) {
                aktar.extUpdate(sessionId) { it.copy(status = TransferStatus.ACTIVE, startedAt = System.currentTimeMillis()) }
                AktarService.ensureRunning(ctx)
            } else {
                owned.remove(sessionId)
                aktar.extEnd(sessionId, TransferStatus.REJECTED, null)
            }
            return ok
        }

        override fun progress(sessionId: String, doneBytes: Long) = pushProgress(sessionId, doneBytes)

        override fun finished(sessionId: String, end: LsEnd, detail: String?, locations: List<String>) {
            owned.remove(sessionId); meters.remove(sessionId); lastUi.remove(sessionId)
            when (end) {
                LsEnd.DONE -> {
                    aktar.extUpdate(sessionId) { it.copy(doneBytes = it.totalBytes, locations = locations) }
                    aktar.extEnd(sessionId, TransferStatus.DONE, null)
                }
                LsEnd.FAILED -> aktar.extEnd(sessionId, TransferStatus.FAILED, detail)
                LsEnd.CANCELLED -> aktar.extEnd(sessionId, TransferStatus.CANCELLED, detail)
            }
        }
    }

    private val core = LsReceiverCore(
        self = ::self, storage = storage, events = events,
        onRegister = { info, ip -> if (list.seen(info, ip, System.currentTimeMillis())) publish() },
    )
    private val server = LsServer(core, tls = { identity?.serverContext() }, strict = { settings.lsStrict.value }, onListenerDown = { listenerDown() })
    private val discovery = LsDiscovery(::self, list, ::publish)
    private var lock: WifiManager.MulticastLock? = null
    private var job: Job? = null
    private var netUp = false
    private var listenerLost = false

    private fun publish() { _devices.value = list.snapshot() }

    /** Ayarlar'daki anahtari izler; acikken ag parcalari calisir. Tekrar cagrilabilir. */
    @Synchronized fun start() {
        if (job != null) return
        job = scope.launch {
            // Yardimci donguler job'un cocuklari: stop() ile biter, yeniden start() ile birikmez.
            launch { while (true) { delay(15_000); core.reap() } }
            launch { settings.lsStrict.collect { refreshWarning() } }
            settings.localSend.collect { on ->
                if (!on) { stopNet(); return@collect }
                // Sertifika uretimi / yuklemesi kilit disinda (stop() ana is parcaciginda beklemesin).
                val id = try { identityStore.loadOrCreate() } catch (e: Exception) {
                    android.util.Log.w("NabizLocalSend", "sertifika hazirlanamadi", e)
                    null
                }
                synchronized(this@LocalSendManager) { if (isActive) startNet(id) }
            }
        }
    }

    @Synchronized fun stop() {
        job?.cancel(); job = null
        stopNet()
    }

    @Synchronized private fun startNet(id: LsIdentity?) {
        if (lock == null) {
            try {
                val wifi = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                lock = wifi.createMulticastLock("nabiz-localsend").apply { setReferenceCounted(false); acquire() }
            } catch (_: Exception) { }
        }
        identity = id
        if (server.start() && !server.tlsActive) identity = null     // TLS sunulamiyorsa https duyurulmaz
        list.selfFingerprint = self().fingerprint
        netUp = true
        listenerLost = false
        refreshWarning()
        discovery.start()
    }

    /** Hazir olduktan sonra dinleyici oldu: on dinleyiciyse duyuru durur, TLS ise http'ye dusulur. */
    @Synchronized private fun listenerDown() {
        if (!netUp) return
        if (!server.running) {
            listenerLost = true
            discovery.stop()
        } else if (!server.tlsActive) {
            identity = null
            list.selfFingerprint = self().fingerprint
        }
        refreshWarning()
    }

    @Synchronized private fun refreshWarning() {
        _warning.value = when {
            !netUp -> null
            listenerLost -> t("LocalSend sunucusu durdu: LocalSend ayarını kapatıp yeniden aç")
            identity != null -> null
            settings.lsStrict.value -> t("Şifreleme hazırlanamadı: “Yalnız şifreli” açık olduğu için gelen LocalSend istekleri reddediliyor")
            else -> t("Şifreleme hazırlanamadı: LocalSend şifresiz (HTTP) çalışıyor")
        }
    }

    @Synchronized private fun stopNet() {
        discovery.stop()
        server.stop()
        pending.values.forEach { it.complete(false) }
        core.shutdown()
        netUp = false
        refreshWarning()
        try { lock?.let { if (it.isHeld) it.release() } } catch (_: Exception) { }
        lock = null
    }

    fun announceNow() = discovery.announceNow()

    // --- Arayuzden (AktarManager devrediyor) ----------------------------------------------------------------------

    fun owns(aid: String): Boolean = owned.containsKey(aid)

    fun accept(aid: String) { pending[aid]?.complete(true) }
    fun reject(aid: String) { pending[aid]?.complete(false) }

    fun cancel(aid: String) {
        pending[aid]?.let { it.complete(false); return }
        when (val o = owned[aid]) {
            is LsSendJob -> scope.launch { o.cancel() }
            else -> scope.launch { core.cancelByUser(aid) }
        }
    }

    // --- Gonderme ---------------------------------------------------------------------------------------------------

    /** Secilen uri'leri LocalSend cihazina gonderir. Cihaz listede yoksa false. Uri okuma izni cagiran tarafta (servis) yasamali. */
    fun send(deviceId: String, uris: List<Uri>): Boolean {
        val device = list.get(deviceId)
        if (device == null || uris.isEmpty() || !settings.localSend.value) return false
        scope.launch {
            val files = ArrayList<AktarFile>()
            val map = HashMap<Int, Uri>()
            for (u in AktarOriginal.resolve(ctx, uris).uris) {
                val f = AktarFiles.describe(ctx, u, files.size) ?: continue
                map[f.fid] = u
                files += f
            }
            if (files.isEmpty()) return@launch
            val aid = UUID.randomUUID().toString()
            val total = files.sumOf { it.boyut }
            val meter = SpeedMeter()
            val job = LsSendJob(
                self(), device,
                files.map { f -> LsSendFile(f) { ctx.contentResolver.openInputStream(map.getValue(f.fid)) ?: throw java.io.IOException(t("dosya açılamadı")) } },
                onAccepted = { aktar.extUpdate(aid) { it.copy(status = TransferStatus.ACTIVE) } },
                onProgress = { b -> pushProgress(aid, b) },
            )
            owned[aid] = job
            aktar.extAdd(TransferInfo(aid, TransferDir.OUT, device.alias, files, TransferStatus.WAITING, startedAt = System.currentTimeMillis(), ls = true))
            meters[aid] = meter
            val r = job.run()
            owned.remove(aid); meters.remove(aid); lastUi.remove(aid)
            when (r) {
                LsSendResult.Done -> { aktar.extUpdate(aid) { it.copy(doneBytes = total) }; aktar.extEnd(aid, TransferStatus.DONE, null) }
                LsSendResult.Rejected -> aktar.extEnd(aid, TransferStatus.REJECTED, t("Reddetti"))
                LsSendResult.Busy -> aktar.extEnd(aid, TransferStatus.FAILED, t("Alıcı meşgul"))
                LsSendResult.PinRequired -> aktar.extEnd(aid, TransferStatus.FAILED, t("Alıcı PIN istiyor"))
                LsSendResult.Cancelled -> aktar.extEnd(aid, TransferStatus.CANCELLED, null)
                is LsSendResult.Failed -> aktar.extEnd(aid, TransferStatus.FAILED, r.detail)
            }
        }
        return true
    }

    private fun pushProgress(aid: String, bytes: Long) {
        val now = System.nanoTime() / 1_000_000
        val prev = lastUi[aid] ?: 0L
        if (now - prev < 200) return
        lastUi[aid] = now
        val speed = meters.getOrPut(aid) { SpeedMeter() }.update(now, bytes)
        aktar.extUpdate(aid) { if (it.status == TransferStatus.ACTIVE) it.copy(doneBytes = bytes, speedBps = speed) else it }
    }
}
