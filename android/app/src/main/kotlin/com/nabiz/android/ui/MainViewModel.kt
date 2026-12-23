package com.nabiz.android.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.nabiz.android.peer.RemoteAddress
import com.nabiz.android.service.NotifStyle
import kotlinx.coroutines.launch
import com.nabiz.android.NabizApp
import com.nabiz.android.peer.LinkState
import com.nabiz.android.peer.PinnedMac
import com.nabiz.android.peer.Snapshot
import com.nabiz.android.stats.PhoneSampler
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

class MainViewModel(app: Application) : AndroidViewModel(app) {
    private val nabiz = app as NabizApp
    // Arayuzun kendi ornegi: servisin net oranini bozmasin.
    private val sampler = PhoneSampler(app)

    val link: StateFlow<LinkState> = nabiz.client.state
    val history get() = nabiz.history
    val pinned: StateFlow<PinnedMac?> = nabiz.store.pinned

    private val _phone = MutableStateFlow<Snapshot?>(null)
    val phone: StateFlow<Snapshot?> = _phone.asStateFlow()

    fun refreshPhone() { _phone.value = sampler.sample() }
    fun confirmSas(ok: Boolean) = nabiz.client.confirmSas(ok)
    fun sendCmd(eylem: String) { nabiz.client.hedef?.let { nabiz.client.sendCmd(it, eylem) } }
    val notifStyle: StateFlow<NotifStyle> = nabiz.notif.style
    fun setNotifStyle(s: NotifStyle) = nabiz.notif.set(s)

    fun remoteAddress(): String = nabiz.store.remoteAddress.orEmpty()
    fun saveRemoteAddress(a: String) { nabiz.store.remoteAddress = a }
    /** TCP baglanti denemesi; sonuc ana iplikte. */
    fun testRemote(a: String, onResult: (Boolean) -> Unit) {
        viewModelScope.launch { onResult(RemoteAddress.probe(a)) }
    }

    val alerts get() = nabiz.alerts
    fun testAlert() = com.nabiz.android.alerts.AlertNotifier.notifyTest(getApplication())

    val shareFlags get() = nabiz.phone.share.flags
    val systemGrants get() = nabiz.phone.systemGrants
    fun setShare(key: com.nabiz.android.phone.ShareKey, on: Boolean) = nabiz.phone.setShare(key, on)
    fun refreshShare() = nabiz.phone.refresh()

    // Bolum 19.2: foto yedekleme
    val backup get() = nabiz.backup
    fun backupEnable(all: Boolean) { viewModelScope.launch(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).enable(all) } }
    fun backupDisable() { viewModelScope.launch(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).disable(); nabiz.phone.sendYedekDurum() } }
    /** "Simdi yedekle": kisitlari beklemeden bir tur (acik ve izin varsa). */
    fun backupNow() { viewModelScope.launch(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).runOnce { false } } }
    suspend fun backupAlbums(): List<String> = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).albums() }
    fun setBackupAlbums(all: Boolean, albums: Set<String>) {
        nabiz.backup.setAlbumsAll(all); nabiz.backup.setAlbums(albums)
        viewModelScope.launch(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).refreshCounts() }
    }
    fun setBackupCharging(on: Boolean) { nabiz.backup.setOnlyCharging(on); com.nabiz.android.yedek.BackupScheduler.apply(nabiz, nabiz.backup) }
    fun setBackupVideos(on: Boolean) {
        nabiz.backup.setVideos(on)
        viewModelScope.launch(kotlinx.coroutines.Dispatchers.IO) { com.nabiz.android.yedek.BackupEngine(nabiz).refreshCounts() }
    }

    val kolay get() = nabiz.kolaySettings
    /** Mac sekmesindeki "Mac medya" kumandasi (bolum 18.5). */
    fun macMedya(eylem: String) { nabiz.client.hedef?.let { nabiz.client.send(it, com.nabiz.android.peer.PeerMessage.MedyaKomut(eylem)) } }

    val ai get() = nabiz.client.ai
    private val _aiSyncing = MutableStateFlow(false)
    /** ai.sync yollandi, yanit (ai.state) bekleniyor; en cok 10 sn. */
    val aiSyncing: StateFlow<Boolean> = _aiSyncing.asStateFlow()
    private var aiSyncJob: kotlinx.coroutines.Job? = null
    init { viewModelScope.launch { nabiz.client.aiAt.collect { _aiSyncing.value = false } } }
    fun aiSync(force: Boolean) {
        nabiz.client.hedef?.let { nabiz.client.aiSync(it, force) }
        _aiSyncing.value = true
        aiSyncJob?.cancel()
        aiSyncJob = viewModelScope.launch { kotlinx.coroutines.delay(10_000); _aiSyncing.value = false }
    }
    val uzakEnabled get() = nabiz.uzakSettings.enabled
    fun setUzakEnabled(on: Boolean) = nabiz.uzakSettings.setEnabled(on)
    val bulutOda get() = nabiz.bulutOda.durum
    fun bulutBaslat() = nabiz.bulutOda.baslat()
    fun bulutDurdur() = nabiz.bulutOda.durdur()
    fun bulutIzin(cid: String, ok: Boolean) = nabiz.bulutOda.izin(cid, ok)
    fun bulutUnut(cid: String) = nabiz.bulutOda.unut(cid)
    fun bulutUnutHepsi() = nabiz.bulutOda.unutHepsi()
    fun bulutSun(cid: String, uris: List<android.net.Uri>) = nabiz.bulutOda.sun(cid, uris)
    val found get() = nabiz.client.found
    fun connectTo(id: String) = nabiz.client.connectTo(id)
    fun rescan() = nabiz.client.rescan()
    /** Kurulum: pinsiz ilk bulunan Mac'e kendiliginden baglanma izni (bkz. NabizClient.pinsizOtomatikAyarla). */
    fun pinsizOtomatik(acik: Boolean) = nabiz.client.pinsizOtomatikAyarla(acik)

    fun unpair() = nabiz.client.unpair()

    // Bolum 24: QR eslesme, ilk acilis kurulumu, baglanti teshisi.
    val qrDurum get() = nabiz.client.qrDurum
    /** Okunan QR metni: gecerliyse eslesme baslar ve null doner; degilse kullaniciya gosterilecek hata. */
    fun qrOkundu(raw: String): String? = when (val r = com.nabiz.android.peer.EslesQrCozucu.coz(raw)) {
        is com.nabiz.android.peer.QrOkuma.Tamam -> { nabiz.client.qrEsles(r.qr); null }
        is com.nabiz.android.peer.QrOkuma.Hata -> com.nabiz.android.peer.EslesMetin.qr(r)
    }
    fun qrSifirla() = nabiz.client.qrSifirla()
    private val agProbe = com.nabiz.android.peer.AndroidNetworkProbe(app)
    fun wifiVar() = agProbe.hasWifi()
    fun agVar() = agProbe.hasNetwork()

    val transfers get() = nabiz.aktar.transfers
    val aktarEnabled get() = nabiz.aktarSettings.enabled
    val aktarAuto get() = nabiz.aktarSettings.autoAccept
    fun setAktarEnabled(on: Boolean) = nabiz.aktarSettings.setEnabled(on)
    fun setAktarAuto(on: Boolean) = nabiz.aktarSettings.setAutoAccept(on)
    fun aktarTemizle() = nabiz.aktar.clearFinished()
    val lsAutoStrangers get() = nabiz.aktarSettings.lsAutoStrangers
    fun setLsAutoStrangers(on: Boolean) = nabiz.aktarSettings.setLsAutoStrangers(on)
    val baloncukAyar get() = nabiz.aktarSettings.baloncuk
    val baloncukOge get() = nabiz.baloncuk.ogeler
    fun setBaloncuk(on: Boolean) = nabiz.aktarSettings.setBaloncuk(on)
    fun aktarCancel(aid: String) = nabiz.aktar.cancel(aid)
    fun aktarAccept(aid: String) = nabiz.aktar.accept(aid)
    fun aktarReject(aid: String) = nabiz.aktar.reject(aid)
    val lsEnabled get() = nabiz.aktarSettings.localSend
    val lsDevices get() = nabiz.localSend.devices
    fun setLsEnabled(on: Boolean) = nabiz.aktarSettings.setLocalSend(on)
    val lsStrict get() = nabiz.aktarSettings.lsStrict
    fun setLsStrict(on: Boolean) = nabiz.aktarSettings.setLsStrict(on)
    val lsWarning get() = nabiz.localSend.warning
    fun lsAnnounce() = nabiz.localSend.announceNow()
}
