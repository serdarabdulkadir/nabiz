package com.nabiz.android

import android.app.Application
import android.os.Build
import com.nabiz.android.aktar.AktarManager
import com.nabiz.android.aktar.AktarSettings
import com.nabiz.android.aktar.AndroidAktarStorage
import com.nabiz.android.alerts.AlertStore
import com.nabiz.android.peer.MacDiscovery
import com.nabiz.android.peer.NabizClient
import com.nabiz.android.peer.AndroidNetworkProbe
import com.nabiz.android.peer.PeerStore
import com.nabiz.android.peer.RelaySupport
import com.nabiz.android.peer.UzakSettings
import com.nabiz.android.bulut.BulutOdaManager
import com.nabiz.android.service.NotifSettings
import com.nabiz.android.stats.PhoneSampler
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

/** Servis ve arayuzun paylastigi tek kanal nesnesi. */
class NabizApp : Application() {
    /** Dil degisince artar; servis (kalici kart) ve widget bunu izleyip yeniden cizer. */
    val dilSurum = kotlinx.coroutines.flow.MutableStateFlow(0)

    override fun onCreate() {
        // Ilk is: dili ayarla (sonraki her t() cagrisi dogru dili gorsun).
        com.nabiz.android.dil.DilAyari.uygula(this)
        super.onCreate()
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        val onceki = com.nabiz.android.dil.Ceviri.dil
        com.nabiz.android.dil.DilAyari.uygula(this)
        if (com.nabiz.android.dil.Ceviri.dil != onceki) dilDegisti()
    }

    /** Dil degisti: bildirim kanali adlari, kalici kart, kutucuk ve widget tazelenir. */
    fun dilDegisti() {
        try {
            com.nabiz.android.aktar.AktarNotifier.ensureChannels(this)
            com.nabiz.android.alerts.AlertNotifier.ensureChannel(this)
            com.nabiz.android.service.MacCardNotification.ensureChannel(this)
        } catch (_: Exception) { }
        dilSurum.value = dilSurum.value + 1
    }

    val store by lazy { PeerStore(this) { com.nabiz.android.phone.ShareSettings.izinHaritasi(this) } }
    val notif by lazy { NotifSettings(this) }
    val sampler by lazy { PhoneSampler(this) }
    val alerts by lazy { AlertStore(this) }
    val history by lazy { com.nabiz.android.stats.HistoryStore() }
    /** Gorunen ad: kullanicinin telefona verdigi ad (Ayarlar > Telefon hakkinda); yoksa model. */
    val deviceName: String by lazy {
        try { android.provider.Settings.Global.getString(contentResolver, android.provider.Settings.Global.DEVICE_NAME) } catch (_: Exception) { null }
            ?.takeIf { it.isNotBlank() } ?: Build.MODEL
    }
    /** Telefon ozellikleri (arama, kisi, bildirim); eslere `client` uzerinden yollar. */
    val phone: com.nabiz.android.phone.PhoneFeatures by lazy { com.nabiz.android.phone.PhoneFeatures(this) { client }.also { p ->
        p.aktarProvider = { aktar }
        p.backupStatus = { if (backup.enabled.value) backup.status.value else null }
    } }
    /** Ayarlar > Fotograf yedekleme (bolum 19.2). */
    val backup by lazy { com.nabiz.android.yedek.BackupSettings(this) }
    val client: NabizClient by lazy {
        val version = try { packageManager.getPackageInfo(packageName, 0).versionName ?: "0" } catch (_: Exception) { "0" }
        NabizClient(
            store, MacDiscovery(this), deviceName, Build.MODEL, version, { sampler.sample() }, phone,
            RelaySupport({ uzakSettings.enabled.value }, { uzakSettings.site }, AndroidNetworkProbe(this)),
        )
    }
    /** Ayarlar > Uzaktan erisim (bulut oda roleyi, bolum 17). */
    val uzakSettings by lazy { UzakSettings(this) }
    /** Telefon bulut oda host'u: "Tarayicidan baglan" (bolum 16). */
    val bulutOda: BulutOdaManager by lazy { aktar.bulut!! }
    val aktarSettings by lazy { AktarSettings(this) }
    /** Bolum 18 anahtarlari ve yoneticisi (pano, link, ekran goruntusu, telefonu bul, medya). */
    val kolaySettings by lazy { com.nabiz.android.kolay.KolaySettings(this) }
    val kolay: com.nabiz.android.kolay.KolayManager by lazy { com.nabiz.android.kolay.KolayManager(this, client, phone, kolaySettings) { aktar } }
    /** Aktar (dosya aktarimi): kontrol mesajlari, veri baglantisi, durum listesi. */
    val aktar: AktarManager by lazy {
        val storage = AndroidAktarStorage(this)
        AktarManager(this, client, aktarSettings, storage, com.nabiz.android.aktar.AktarHistoryStore(java.io.File(filesDir, "aktar_gecmis.json")), { kolaySettings.ekranSormadan.value }).also { m ->
            // Yedeklenmeyen klasor; PKCS12 parolasi eslesme anahtariyla ayni Keystore sarmasiyla korunur.
            val lsIdentity = com.nabiz.android.localsend.LsIdentityStore(
                java.io.File(noBackupFilesDir, "localsend"), wrap = { store.encrypt(it) }, unwrap = { store.decrypt(it) },
            ) { deviceName }
            m.baloncukAktif = { aktarSettings.baloncuk.value && (planda.value || android.provider.Settings.canDrawOverlays(this)) }
            m.bulut = BulutOdaManager(this, m, storage, uzakSettings) { deviceName }
            m.ls = com.nabiz.android.localsend.LocalSendManager(this, aktarSettings, m, storage, lsIdentity, nabizId = { store.deviceId }) { deviceName }
        }
    }
    /** Bolum 22: Mac'ten kamera ve belge tarama istekleri. */
    val dalga3 by lazy { com.nabiz.android.kamera.Dalga3Yonetici(this) }
    /** Uygulama ekranda mi (MainActivity onStart/onStop): evetse baloncuk overlay yerine uygulama ici kart. */
    val planda = kotlinx.coroutines.flow.MutableStateFlow(false)
    /** Gelen istek baloncugu durumu (aktarim teklifleri + tarayici izinleri). */
    val baloncuk: com.nabiz.android.aktar.BaloncukDenetleyici by lazy {
        com.nabiz.android.aktar.BaloncukDenetleyici(
            aktar.transfers,
            bulutOda.durum.map { d ->
                d.istemciler.filter { it.izin == com.nabiz.android.bulut.BulutOdaIzin.BEKLIYOR && it.bagli }
                    .map { com.nabiz.android.aktar.WebIzinIstek(it.cid, it.ad, it.glif) }
            }.distinctUntilChanged(),
        )
    }
    /** LocalSend (kesif, sunucu, istemci); `aktar` ile ayni liste ve bildirimleri kullanir. */
    val localSend: com.nabiz.android.localsend.LocalSendManager get() = aktar.ls!!
}
