package com.nabiz.android.phone

import com.nabiz.android.dil.t
import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.SystemClock
import android.provider.CallLog
import android.provider.ContactsContract
import androidx.core.content.ContextCompat
import com.nabiz.android.notif.NotifHub
import com.nabiz.android.peer.EsId
import com.nabiz.android.peer.EsYolu
import com.nabiz.android.peer.PeerMessage
import com.nabiz.android.peer.PhoneHost
import com.nabiz.android.peer.PhoneNotif
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/**
 * Telefon ozelliklerinin tek giris noktasi: anahtarlar, sistem izinleri, arama, kisi/arama gecmisi ve bildirim.
 * Mac'ten gelen istekler `handle` ile islenir; izin yokken `error` {izin_yok}.
 * `yol`: eslere mesaj yollar (oturum yoksa sessizce atilir). Yayin izni olan eslere, yanit isteyene gider.
 */
class PhoneFeatures(context: Context, private val yol: () -> EsYolu) : PhoneHost {
    private val app = context.applicationContext
    /** Kanal istisnasi (cerceve, kapali soket) uygulamayi dusurmesin. */
    private fun send(es: EsId, m: PeerMessage) { try { yol().gonder(es, m) } catch (_: Exception) { } }
    /** Hazir ve (`key` verildiyse) izinli her ese. */
    private fun yay(key: ShareKey?, m: PeerMessage) {
        try { yol().let { y -> y.hazirEsler().forEach { if (key == null || y.izinli(it, key.wire)) y.gonder(it, m) } } } catch (_: Exception) { }
    }
    val share = ShareSettings(app)
    val controller = PhoneController(app) { share.flags.value }
    private val reader = ContactsReader(app)
    /** Bolum 19: dosyalar (Aktar yoneticisi NabizApp tarafindan gec baglanir) ve SMS. */
    @Volatile var aktarProvider: (() -> com.nabiz.android.aktar.AktarManager)? = null
    private val files = com.nabiz.android.dosya.FileService(app) { aktarProvider?.invoke() }
    private val smsSvc = com.nabiz.android.sms.SmsService(app, { es -> flags(es).kisiler }, ::send)
    /** Bolum 19.2 foto yedekleme ayari (tek ornek NabizApp.backup). */
    @Volatile var backupStatus: (() -> com.nabiz.android.peer.YedekDurum?)? = null
    /** Bolum 21: telefon kontrolu (kilitle, uyandir, zil modu, tel.state). */
    val telKontrol = TelKontrol(app, { share.flags.value.kilit }, { yay(null, it) })
    val notifs = NotifHub(app, { share.flags.value }, { yay(ShareKey.BILDIRIMLER, it) }, ::refresh)
    /** Bolum 18 mesajlari (pano, link, bul, medya komutu): KolayManager baglar. */
    @Volatile var kolay: (suspend (EsId, PeerMessage) -> List<PeerMessage>)? = null
    /** Bolum 23.4: tek seferlik konum. */
    private val konum = KonumServisi(app)

    private val _perm = MutableStateFlow(computePermState(share.flags.value, grants()))
    /** Mac'e bildirilen durum: anahtar acik VE sistem izni verilmis. */
    val perm: StateFlow<PeerMessage.PermState> = _perm.asStateFlow()

    private val _grants = MutableStateFlow(grants())
    /** Arayuz icin: sistem izinleri (anahtardan bagimsiz). */
    val systemGrants: StateFlow<SystemGrants> = _grants.asStateFlow()

    private fun has(p: String) = ContextCompat.checkSelfPermission(app, p) == PackageManager.PERMISSION_GRANTED

    private fun grants() = SystemGrants(
        bildirimErisimi = notifs.accessGranted(),
        bildirimBagli = notifs.connected,
        cagri = controller.hasCallPermissions(),
        kisiler = has(Manifest.permission.READ_CONTACTS),
        aramaGecmisi = com.nabiz.android.Surum.aramaGecmisiVar && has(Manifest.permission.READ_CALL_LOG),
        dosyalar = com.nabiz.android.Surum.dosyalarVar && com.nabiz.android.dosya.FileService.granted(app),
        sms = com.nabiz.android.Surum.smsVar && com.nabiz.android.sms.SmsService.granted(app),
        kilit = TelKontrol.adminActive(app),
        rahatsizEtme = TelKontrol.policyAccessGranted(app),
        konum = has(Manifest.permission.ACCESS_FINE_LOCATION),
    )

    /** Anahtar ya da sistem izni degisti (arayuz donusu, izin sonucu, listener baglanti degisimi). */
    fun refresh() {
        controller.ensureStarted()
        val g = grants()
        _grants.value = g
        _perm.value = computePermState(share.flags.value, g)
    }

    /** Bu es icin gecerli anahtarlar. */
    private fun flags(es: EsId): ShareFlags = share.flags.value.esIcin { yol().izinli(es, it.wire) }

    fun setShare(key: ShareKey, on: Boolean) {
        share.set(key, on)
        yol().izinYaz(key.wire, on)
        if (key == ShareKey.KILIT && !on) TelKontrol.removeAdmin(app)
        refresh()
    }

    /** NabizService yasam dongusune baglanir: izin degisimini, arama durumunu ve rehber/arama kaydi degisimini Mac'e iletir. */
    fun start(scope: CoroutineScope) {
        refresh()
        telKontrol.start()
        scope.launch {
            var prev: PeerMessage.PermState? = null
            perm.collect { p ->
                val before = prev
                prev = p
                if (before == null) return@collect   // oturum kurulurken client zaten yollar
                yol().hazirEsler().forEach { send(it, permState(it)) }
                if (p.bildirimler && !before.bildirimler) {
                    notifs.onSessionStart()
                    yay(ShareKey.BILDIRIMLER, PeerMessage.NotifList(withContext(Dispatchers.Default) { notifs.list() }))
                }
            }
        }
        scope.launch {
            combine(controller.call, perm.map { it.cagriYonetimi }.distinctUntilChanged()) { c, on -> if (on) c else CallInfo() }
                .distinctUntilChanged()
                .collect { yay(ShareKey.CAGRI, it.toMessage(SystemClock.elapsedRealtime())) }
        }
        scope.launch { reader.changes(ContactsContract.Contacts.CONTENT_URI).collect { if (perm.value.kisiler) yay(ShareKey.KISILER, PeerMessage.ContactsChanged()) } }
        scope.launch { reader.changes(CallLog.Calls.CONTENT_URI).collect { if (perm.value.aramaGecmisi) yay(ShareKey.ARAMA_GECMISI, PeerMessage.CallLogChanged()) } }
    }

    /** Servis kapanirken: arama dinleyicisi ve alicisi kaldirilir. */
    fun stop() { controller.stop(); telKontrol.stop() }

    // --- PhoneHost ---

    override fun onSessionStart(es: EsId) {
        notifs.onSessionStart()
        sendYedekDurum()
        telKontrol.publish(zorla = true)
    }

    /** Foto yedekleme aciksa son durumu yalniz yedek hedefine (birincil es) yollar. */
    fun sendYedekDurum() { backupStatus?.invoke()?.let { d -> yol().birincil?.let { send(it, d) } } }

    fun onSmsReceived(numara: String, text: String, tsMs: Long) {
        yol().hazirEsler().forEach { if (smsEnabled(flags(it), grants())) smsSvc.onReceived(it, numara, text, tsMs) }
    }

    fun onSmsSentPart(istekId: String, resultCode: Int) = smsSvc.onSentPart(istekId, resultCode)

    override fun permState(es: EsId): PeerMessage.PermState = computePermState(flags(es), grants())

    override fun callState(es: EsId): PeerMessage.CallState =
        if (permState(es).cagriYonetimi) controller.call.value.toMessage(SystemClock.elapsedRealtime()) else PeerMessage.CallState("bosta")

    override fun notifList(es: EsId): List<PhoneNotif>? =
        if (permState(es).bildirimler) notifs.list() else null

    private fun denied(id: Long?, key: String) = listOf<PeerMessage>(PeerMessage.Err("izin_yok", key, id))

    private fun result(id: Long?, r: ActionResult): List<PeerMessage> = when (r) {
        ActionResult.OK -> emptyList()
        ActionResult.NO_PERMISSION -> denied(id, "cagriYonetimi")
        ActionResult.UNSUPPORTED -> listOf(PeerMessage.Err("desteklenmiyor", t("Bu telefon aramayı uygulamadan sonlandırmaya izin vermiyor"), id))
        ActionResult.INVALID -> listOf(PeerMessage.Err("gecersiz_istek", "numara", id))
        ActionResult.FAILED -> listOf(PeerMessage.Err("hata", t("İşlem yapılamadı"), id))
    }

    override suspend fun handle(es: EsId, m: PeerMessage): List<PeerMessage> {
        val p = permState(es)
        val f = flags(es)
        // Bildirim istekleri: anahtar/erisim yoksa izin_yok; ikisi de tamam ama dinleyici bagli degilse dinleyici_yok.
        val notifPerm = f.bildirimler && notifs.accessGranted()
        val notifOk = notifPerm && notifs.connected
        fun notifDenied(id: Long?) = if (!notifPerm) denied(id, "bildirimler") else listOf<PeerMessage>(PeerMessage.Err("dinleyici_yok", "bildirimler", id))
        return when (m) {
            is PeerMessage.CallAnswer -> if (!p.cagriYonetimi) denied(m.id, "cagriYonetimi") else result(m.id, controller.answer())
            is PeerMessage.CallReject, is PeerMessage.CallHangup ->
                if (!p.cagriYonetimi) denied(m.id, "cagriYonetimi") else result(m.id, controller.endCall())
            is PeerMessage.CallDial -> if (!p.cagriYonetimi) denied(m.id, "cagriYonetimi") else result(m.id, controller.dial(m.numara))
            is PeerMessage.ContactsSync ->
                if (!p.kisiler) denied(m.id, "kisiler")
                else {
                    val off = m.ofset.coerceAtLeast(0)
                    val page = reader.contactsPage(off, m.adet)
                    listOf(PeerMessage.ContactsPage(off, page.toplam, ContactPaging.isLast(off, page.kisiler.size, page.toplam), page.kisiler, m.id))
                }
            is PeerMessage.CallLogSync ->
                if (!p.aramaGecmisi) denied(m.id, "aramaGecmisi")
                else {
                    val off = m.ofset.coerceAtLeast(0)
                    val page = reader.callLogPage(off, m.adet)
                    listOf(PeerMessage.CallLogPage(off, page.toplam, ContactPaging.isLast(off, page.kayitlar.size, page.toplam), page.kayitlar, m.id))
                }
            is com.nabiz.android.peer.DosyaListe, is com.nabiz.android.peer.DosyaIste, is com.nabiz.android.peer.DosyaKucuk ->
                if (!filesEnabled(f, grants())) denied(m.id, "dosyalar")
                else when (m) {
                    is com.nabiz.android.peer.DosyaListe -> files.list(m)
                    is com.nabiz.android.peer.DosyaIste -> files.request(es, m)
                    is com.nabiz.android.peer.DosyaKucuk -> files.thumb(m)
                    else -> emptyList()
                }
            is com.nabiz.android.peer.SmsKonusmalar, is com.nabiz.android.peer.SmsMesajlar, is com.nabiz.android.peer.SmsGonder ->
                if (!smsEnabled(f, grants())) denied(m.id, "sms")
                else when (m) {
                    is com.nabiz.android.peer.SmsKonusmalar -> smsSvc.conversations(es, m)
                    is com.nabiz.android.peer.SmsMesajlar -> smsSvc.messages(es, m)
                    is com.nabiz.android.peer.SmsGonder -> smsSvc.send(es, m)
                    else -> emptyList()
                }
            is com.nabiz.android.peer.TelCmd ->
                if (!yol().izinli(es, "komut") || (m.eylem == "kilitle" && !yol().izinli(es, ShareKey.KILIT.wire))) listOf(com.nabiz.android.peer.TelCmdResult(m.eylem, "kapali", m.id))
                else listOf(telKontrol.handle(m))
            is com.nabiz.android.peer.KonumIste ->
                if (!konumEnabled(f, grants())) denied(m.id, "konum") else listOf(konum.yanit(m.id))
            is PeerMessage.NotifDismiss -> if (!notifOk) notifDenied(m.id) else { notifs.dismiss(m.anahtar); emptyList() }
            is PeerMessage.NotifClear -> if (!notifOk) notifDenied(m.id) else { notifs.clear(); emptyList() }
            is PeerMessage.NotifReply ->
                if (!notifPerm) denied(m.id, "bildirimler")
                else if (!notifOk) listOf(PeerMessage.NotifResult(m.anahtar, "desteklenmiyor", m.id))
                else listOf(PeerMessage.NotifResult(m.anahtar, notifs.reply(m.anahtar, m.metin), m.id))
            else -> kolay?.invoke(es, m) ?: emptyList()
        }
    }
}
