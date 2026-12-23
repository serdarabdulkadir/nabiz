// Bir esin (eslesmis telefonun) durumu: Snapshot'i, telefon verisi, o esten gelen komutlar ve o ese gonderim.
// Sunucu, oturumlar, eslesme ve es listesi EsYonetici'dedir. Protokol: docs/protokol.md.
import SwiftUI
import SystemConfiguration
import NabizCore

/// Teshis satirinda cozum dugmesi gerektiren kopus nedenleri (docs/protokol.md bolum 24.4).
enum PhoneLinkReason: Equatable {
    case anahtarDegisti, surumUyumsuz
}

enum PhoneLink: Equatable {
    case dinliyor            // baglanti yok
    case elSikisma           // baglandi, el sikisma suruyor
    case sasBekliyor
    case bagli
}

@MainActor @Observable
final class PhoneModel {
    /// Arayuzun okudugu "secili es" cephesi.
    static var shared: PhoneModel { EsYonetici.shared.secili }

    /// Bu nesnenin esi (acik anahtar); eslesme yoksa nil. Yalniz EsYonetici yazar.
    var es: Data?
    /// Yalniz EsYonetici yazar.
    var link: PhoneLink = .dinliyor
    // Eslesme ve dinleyici durumu eslerden bagimsizdir (EsYonetici).
    var sas: String? { EsYonetici.shared.sas }
    var listenError: String? { EsYonetici.shared.listenError }
    var lastError: String? { EsYonetici.shared.lastError }
    /// Son kopusun cozum gerektiren nedeni (bolum 24.4 teshis satiri); yeni oturum kurulunca silinir.
    var kopmaNedeni: PhoneLinkReason? { EsYonetici.shared.kopmaNedeni }
    var paired: PairedPhone? { es.flatMap { EsYonetici.shared.eslesmis($0) } }
    private(set) var phoneName: String?
    private(set) var phoneModel: String?
    /// Aktif oturumdaki telefonun cihazId'si ve adresi (hello'dan); LocalSend cift avatar filtresi icin.
    private(set) var phoneDeviceId: String?
    private(set) var phoneHost: String?
    private(set) var snapshot: Snapshot?
    private(set) var lastSeen: Date?
    /// Son 5 RTT olcumunun ortancasi (ms); olcum yoksa nil.
    private(set) var latencyMs: Int?
    /// Aktif oturum uzak oda uzerinden mi (docs/protokol.md bolum 17); yerelde false.
    private(set) var remote = false
    /// Telefonu bul calisiyor mu (18.4) ve telefonun "Simdi caliyor" durumu (18.5, yalniz bellekte).
    private(set) var finding = false
    private(set) var media: MedyaDurum?
    /// Telefon kontrolu (bolum 21): son `tel.state` ve son komutun sonucu (yalniz bellekte).
    private(set) var telState: TelState?
    private(set) var telSonuc: (eylem: TelEylem, sonuc: TelSonuc)?

    // Telefon verisi (bolum 10): yalniz bellekte; baglanti kopunca / izin kapaninca silinir.
    private(set) var perm = PermState()
    private(set) var callState = CallState(durum: .bosta)
    private(set) var callStartedAt: Date?
    private(set) var feed = NotificationFeed()
    private(set) var contacts = ContactsIndex()
    private(set) var contactBook: [ContactRecord] = []
    private(set) var contactsTotal: Int?
    private(set) var contactsLoading = false
    private(set) var callLog: [CallLogEntry]?
    private(set) var callLogLoading = false
    /// Son yanit sonucu (anahtar -> sonuc); yeni yanitta silinir.
    private(set) var replyResults: [String: NotifResult] = [:]
    private var icons: [String: NSImage] = [:]   // paket -> ikon (bellek)

    var notifications: [PhoneNotification] { feed.items }
    func icon(for paket: String) -> NSImage? { icons[paket] }
    func contact(for number: String?) -> ContactRecord? { contacts.match(number: number) }

    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var housekeeping: Task<Void, Never>?
    @ObservationIgnored private var interval = 10
    @ObservationIgnored var lastReceived = Date()
    @ObservationIgnored var lastSent = Date()
    @ObservationIgnored private var rtt = RTTTracker()
    @ObservationIgnored var lastPing = Date()
    @ObservationIgnored private var requestId = 100
    @ObservationIgnored private var findTask: Task<Void, Never>?
    @ObservationIgnored private var lastAISent: (at: Date, providers: [AIWireProvider])?
    @ObservationIgnored private var aiPendingSend = false
    @ObservationIgnored private var repliedAt: [String: Date] = [:]   // Mac'ten yanitlanan anahtar -> an (banner bastirma)
    @ObservationIgnored private var contactsLoaded = false
    @ObservationIgnored private var contactsDirty = false
    @ObservationIgnored private var callLogLoaded = false
    @ObservationIgnored private var callLogDirty = false
    private static let contactPageSize = 40, callLogPageSize = 100, callLogLimit = 300

    var isConnected: Bool { link == .bagli }

    func start() { EsYonetici.shared.start() }

    // MARK: Disaridan cagrilar

    var eslesBilgisi: (id: String, ad: String, pk: Data, port: UInt16) { EsYonetici.shared.eslesBilgisi }

    func confirmSAS(accepted: Bool) { EsYonetici.shared.confirmSAS(accepted: accepted) }

    /// Bu esle eslesmeyi unut: pin silinir, baglanti kapanir.
    func forget() { if let es { EsYonetici.shared.unut(es) } }

    /// Mac paneli acildi/kapandi: telefona yeni `sub` gonderilir (2 sn / 10 sn).
    func panelOpenChanged(_ open: Bool) {
        guard link == .bagli else { return }
        send(.sub(aralikSn: open ? 2 : 10))
    }

    // MARK: Aktar koprusu (AktarModel kullanir)

    /// Bu esin aktif oturumunun Aktar anahtar malzemesi (okm[0..64)); oturum yoksa nil.
    var aktarKeyMaterial: Data? { es.flatMap { EsYonetici.shared.aktarAnahtari($0) } }
    /// Bu esin baglandigi adres (normallestirilmis).
    var aktarPeerHost: String? { es.flatMap { EsYonetici.shared.adres($0) } }
    /// Gunluk kolayliklar (bolum 18) mesajlari: bu ese.
    func sendGunluk(_ message: PeerMessage) { send(message) }

    /// Telefon kontrolu (bolum 21): komutu yollar; sonuc `tel.cmd.result` ile gelir.
    func telefonKomutu(_ eylem: TelEylem) {
        guard link == .bagli else { return }
        telSonuc = nil
        send(.telCmd(eylem))
    }

    /// Telefon kontrolu yanitlari (bolum 21).
    private func telSonucGeldi(_ eylem: TelEylem, _ sonuc: TelSonuc) {
        telSonuc = (eylem, sonuc)
        // Zil modu degisince telefon tel.state de yollar; sonuc tamam degilse eski durum kalir.
    }

    /// Telefonu bul (18.4): telefon `sure` sn calar; `bul.dur` gelince ya da sure dolunca biter.
    func findPhone(sure: Int = BulSinir.varsayilanSn) {
        guard link == .bagli else { return }
        finding = true
        send(.bul(sure: sure))
        findTask?.cancel()
        findTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(sure + 5))
            guard !Task.isCancelled else { return }
            self?.finding = false
        }
    }

    func stopFinding() {
        finding = false
        findTask?.cancel(); findTask = nil
        send(.bulDur)
    }

    /// Bu esin oturumu bitti (kapandi ya da yenisi devraldi): eski veri yaniltmasin, karolar gosterilmez; son gorulme kalir.
    /// `es`: biten oturumun esi.
    func oturumBitti(es: Data) {
        statsTask?.cancel(); statsTask = nil
        AktarModel.shared.sessionEnded(es: es)
        snapshot = nil
        finding = false; findTask?.cancel(); findTask = nil
        media = nil
        telState = nil; telSonuc = nil
        remote = false
        rtt.reset(); latencyMs = nil
        phoneDeviceId = nil; phoneHost = nil
        clearPhoneData(es: es)
    }

    /// Oturum dogrulandi: baslangic mesajlari.
    func oturumKuruldu(ad: String, remote uzak: Bool) {
        lastReceived = Date(); lastSent = Date()
        interval = 10
        rtt.reset(); latencyMs = nil
        remote = uzak
        phoneName = ad
        lastSeen = Date()
        send(.sub(aralikSn: MonitorModel.shared.panelOpen ? 2 : 10))
        sendStats(id: nil)
        macDurumu(MacStateMonitor.shared.locked, MacStateMonitor.shared.screenOff, false)
        lastAISent = nil
        sendAIState()
        sendPing()
        restartStatsLoop()
    }

    /// Bu esin aktif oturumundan gelen mesaj.
    func mesaj(_ env: PeerEnvelope) {
        guard let es else { return }
        lastSeen = Date()
        switch env.message {
        case .hello(let h):
            phoneName = h.ad; phoneModel = h.model
            phoneDeviceId = h.cihazId
            phoneHost = EsYonetici.shared.adres(es)
            EsYonetici.shared.helloGeldi(h, es: es)
        case .ping: send(.pong, id: env.id)
        case .pong:
            if rtt.pongReceived(id: env.id, at: ProcessInfo.processInfo.systemUptime) != nil { latencyMs = rtt.medianMs }
        case .cmdResult, .macState: break
        case .error(let e):
            // Izin yokken istek islenmez: bekleyen yukleme bayragi takili kalmasin.
            if e.kod == "yol_gecersiz" { DosyaModel.shared.yolGecersizGeldi(es: es) }
            if e.kod == "zaman_asimi" { KonumModel.shared.hataGeldi(e.kod, es: es) }
            guard e.kod == "izin_yok" else { break }
            if e.mesaj == "dosyalar" { DosyaModel.shared.izinYokGeldi(es: es) }
            if e.mesaj == "sms" { SmsModel.shared.izinYokGeldi(es: es) }
            if e.mesaj == "konum" { KonumModel.shared.hataGeldi(e.kod, es: es) }
            if e.mesaj == "kisiler" { contactsLoading = false; contactsDirty = false }
            if e.mesaj == "aramaGecmisi" { callLogLoading = false; callLogDirty = false }
        case .permState(let p): applyPerm(p)
        case .callState(let new):
            updateCallClock(old: callState, new: new)
            callState = new
            CallBubbleController.shared.update()
        case .contactsPage(let page): applyContactsPage(page)
        case .contactsChanged: if perm.kisiler { requestContacts(restart: true) }
        case .callLogPage(let page): applyCallLogPage(page)
        case .callLogChanged: if perm.aramaGecmisi { requestCallLog(restart: true) }
        case .notifList(let list):
            guard perm.bildirimler else { break }
            list.forEach(cacheIcon)
            feed.replace(with: list)
        case .notifPosted(let n):
            guard perm.bildirimler else { break }
            cacheIcon(n)
            let changed = feed.posted(n)
            let recentlyReplied = repliedAt[n.anahtar].map { Date().timeIntervalSince($0) < 10 } ?? false
            if changed && !recentlyReplied { AlertCenter.shared.phoneNotification(n, es: es) }
        case .notifRemoved(let key):
            feed.removed(key)
            AlertCenter.shared.removePhoneNotifications(keys: [key], es: es)
        case .notifResult(let key, let result): replyResults[key] = result
        case .aiSync(let force):
            // Yenileme bitince (gerekmediyse hemen) ai.state, 10 sn kisitina takilmadan yalniz bu yanit icin.
            AIStore.shared.sync(force: force) { [weak self] in self?.sendAIState(always: true) }
        case .aktarTeklif(let t): AktarModel.shared.offerReceived(t, es: es)
        case .aktarYanit(let y): AktarModel.shared.replyReceived(y, es: es)
        case .aktarIptal(let i): AktarModel.shared.cancelReceived(i, es: es)
        case .aktarBitti(let b): AktarModel.shared.doneReceived(b, es: es)
        case .pano(let p): Gunluk.shared.panoGeldi(p, es: es)
        case .linkAc(let u): Gunluk.shared.linkGeldi(u, es: es)
        case .bul: break   // mac->tel yonu; telefondan gelmez
        case .bulDur: finding = false; findTask?.cancel(); findTask = nil
        case .medyaDurum(let d):
            media = d.bos ? nil : d
            MedyaTuslari.shared.karsiDurum(es: es, caliyor: d.caliyor == true)
        case .medyaKomut(let k): Gunluk.shared.medyaKomutu(k, es: es)
        case .dosyaSayfa(let v): DosyaModel.shared.sayfaGeldi(v, es: es)
        case .dosyaKucuk(let v): DosyaModel.shared.kucukGeldi(v, es: es)
        case .yedekDurum(let v): YedekModel.shared.durumGeldi(v, es: es)
        case .smsKonusmaSayfa(let v): SmsModel.shared.konusmaSayfaGeldi(v, es: es)
        case .smsMesajSayfa(let v): SmsModel.shared.mesajSayfaGeldi(v, es: es)
        case .smsGelen(let v): SmsModel.shared.gelen(v, es: es)
        case .smsSonuc(let v): SmsModel.shared.sonucGeldi(v, es: es)
        case .telState(let v): telState = v
        case .telCmdResult(let e, let r): telSonucGeldi(e, r)
        case .telCmd: break   // mac->tel yonu; telefondan gelmez
        case .kameraDurum(let d): KameraModel.shared.durumGeldi(d, es: es)
        case .kameraKapat: KameraModel.shared.uzakKapatti(es: es)
        case .kumandaFare, .kumandaTik, .kumandaKaydir, .kumandaKlavye, .kumandaMutlak: KumandaAlici.shared.isle(env.message, es: es)
        case .kameraAc, .kameraAyar, .kameraFoto, .taraIste, .kumandaDurum: break   // mac->tel yonu; telefondan gelmez
        case .macdosyaListe, .macdosyaIste, .macdosyaKucuk, .macdosyaOnizle: MacDosyaSunucu.shared.isle(env.message, id: env.id, es: es)
        case .ekranIste(let i): EkranPaylasim.shared.isle(i, id: env.id, es: es)
        case .konum(let k): KonumModel.shared.geldi(k, es: es)
        case .macNotif, .macdosyaSayfa, .macdosyaOnizleme, .ekranGoruntu, .konumIste: break   // mac->tel yonu; telefondan gelmez
        case .eslesQr, .eslesTamam: break   // yalniz oturum kurulmadan (PeerSession isler)
        case .eslesUnut: break   // bolum 26.4; simdilik yok sayilir (davranis degismez)
        case .dosyaListe, .dosyaIste, .smsKonusmalar, .smsMesajlar, .smsGonder: break   // mac->tel yonu; telefondan gelmez
        case .callAnswer, .callReject, .callHangup, .callDial, .contactsSync, .callLogSync,
             .notifDismiss, .notifClear, .notifReply, .aiState: break   // mac->tel yonu; telefondan gelmez
        case .stats(let s):
            snapshot = s
            AlertCenter.shared.phoneSnapshot(s, ready: link == .bagli, name: phoneName ?? paired?.name, es: es)
        case .sub(let n):
            interval = n
            restartStatsLoop()
            sendStats(id: nil)
        case .cmd(let action): runCommand(action, id: env.id)
        }
    }

    // MARK: Telefon verisi

    private func nextId() -> Int { requestId += 1; return requestId }

    private func clearPhoneData(es: Data) {
        perm = PermState()
        callState = CallState(durum: .bosta); callStartedAt = nil
        feed.clear(); icons = [:]; replyResults = [:]; repliedAt = [:]
        clearContacts(); clearCallLog()
        DosyaModel.shared.sifirla(es: es); SmsModel.shared.sifirla(es: es); YedekModel.shared.sifirla(es: es)
        AlertCenter.shared.removePhoneNotifications(keys: nil, es: es)
        CallBubbleController.shared.update()
    }

    private func clearContacts() {
        contacts.reset(); contactBook = []; contactsTotal = nil
        contactsLoading = false; contactsLoaded = false; contactsDirty = false
    }

    private func clearCallLog() {
        callLog = nil; callLogLoading = false; callLogLoaded = false; callLogDirty = false
    }

    private func applyPerm(_ p: PermState) {
        perm = p
        if !p.bildirimler {
            feed.clear(); icons = [:]; replyResults = [:]
            if let es { AlertCenter.shared.removePhoneNotifications(keys: nil, es: es) }
        }
        if !p.kisiler { clearContacts() } else if !contactsLoaded && !contactsLoading { requestContacts(from: 0) }
        if !p.aramaGecmisi { clearCallLog() } else if !callLogLoaded && !callLogLoading { requestCallLog(from: 0) }
        CallBubbleController.shared.update()
    }

    private func cacheIcon(_ n: PhoneNotification) {
        guard icons[n.paket] == nil, let b64 = n.ikon, let data = Data(base64Encoded: b64),
              let img = NSImage(data: data) else { return }
        icons[n.paket] = img
    }

    /// `restart`: degisiklik bildirimi; sayfalar akiyorsa bitince bastan tekrar istenir.
    private func requestContacts(from offset: Int = 0, restart: Bool = false) {
        if restart && contactsLoading { contactsDirty = true; return }
        contactsLoading = true
        send(.contactsSync(ContactsSync(ofset: offset, adet: Self.contactPageSize)), id: nextId())
    }

    private func requestCallLog(from offset: Int = 0, restart: Bool = false) {
        if restart && callLogLoading { callLogDirty = true; return }
        callLogLoading = true
        send(.callLogSync(CallLogSync(ofset: offset, adet: Self.callLogPageSize)), id: nextId())
    }

    private func applyContactsPage(_ page: ContactsPage) {
        guard perm.kisiler else { return }
        if page.ofset == 0 { contactBook = []; contacts.reset() }
        guard page.ofset == contactBook.count else { contactsLoading = false; contactsDirty = false; return }   // sira disi sayfa
        contactBook.append(contentsOf: page.kisiler)
        contacts.sync(with: contactBook)
        contactsTotal = page.toplam
        if page.son || page.kisiler.isEmpty || contactBook.count >= page.toplam {
            contactsLoaded = true; contactsLoading = false
            if contactsDirty { contactsDirty = false; requestContacts(from: 0) }
        } else {
            requestContacts(from: contactBook.count)
        }
    }

    private func applyCallLogPage(_ page: CallLogPage) {
        guard perm.aramaGecmisi else { return }
        var log = page.ofset == 0 ? [] : (callLog ?? [])
        guard page.ofset == log.count else { callLogLoading = false; callLogDirty = false; return }
        log.append(contentsOf: page.kayitlar)
        callLog = log
        if page.son || page.kayitlar.isEmpty || log.count >= Self.callLogLimit {
            callLogLoaded = true; callLogLoading = false
            if callLogDirty { callLogDirty = false; requestCallLog(from: 0) }
        } else {
            requestCallLog(from: log.count)
        }
    }

    private func updateCallClock(old: CallState, new: CallState) {
        guard new.durum == .acik else { callStartedAt = nil; return }
        if let s = new.sureSn { callStartedAt = Date().addingTimeInterval(-TimeInterval(s)) }
        else if old.durum != .acik || callStartedAt == nil { callStartedAt = Date() }
    }

    // Eylemler (izin yoksa telefon `izin_yok` doner; Mac hic gondermez).
    func answer() { if perm.cagriYonetimi { send(.callAnswer, id: nextId()) } }
    func reject() { if perm.cagriYonetimi { send(.callReject, id: nextId()) } }
    func hangup() { if perm.cagriYonetimi { send(.callHangup, id: nextId()) } }

    /// Yalniz tus karakterleri (0-9 + * #) gonderilir.
    func dial(_ raw: String) {
        let number = ContactText.dialable(raw)
        guard perm.cagriYonetimi, !number.isEmpty else { return }
        send(.callDial(numara: number), id: nextId())
    }

    func dismiss(_ key: String) { if perm.bildirimler { send(.notifDismiss(anahtar: key), id: nextId()) } }
    func clearAll() { if perm.bildirimler { send(.notifClear, id: nextId()) } }

    func reply(_ key: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard perm.bildirimler, !t.isEmpty else { return }
        replyResults[key] = nil
        repliedAt[key] = Date()
        send(.notifReply(anahtar: key, metin: t), id: nextId())
    }

    // MARK: AI limitleri (bolum 12)

    /// Veri ya da ayar degisti: en sik 10 sn'de bir, yalniz icerik degistiyse gonderilir.
    func aiChanged() {
        guard link == .bagli else { return }
        if let last = lastAISent, Date().timeIntervalSince(last.at) < 10 {
            guard !aiPendingSend else { return }
            aiPendingSend = true
            let wait = max(0.5, 10 - Date().timeIntervalSince(last.at))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                self?.aiPendingSend = false
                self?.sendAIState()
            }
            return
        }
        sendAIState()
    }

    /// `always`: ai.sync yaniti; icerik ayniysa da yollanir (telefon "yenileniyor" gostergesini kapatir).
    private func sendAIState(always: Bool = false) {
        guard link == .bagli else { return }
        let providers = AIStore.shared.wireProviders()
        if !always, let last = lastAISent, last.providers == providers { return }
        lastAISent = (Date(), providers)
        send(.aiState(providers))
    }

    // MARK: Gonderim

    private func send(_ message: PeerMessage, id: Int? = nil) {
        EsYonetici.shared.gonder(message, es: es, id: id)
    }

    func macDurumu(_ locked: Bool, _ screenOff: Bool, _ sleeping: Bool) {
        guard link == .bagli else { return }
        send(.macState(kilitli: locked, ekranKapali: screenOff, uykuyaGidiyor: sleeping))
    }

    private func sendStats(id: Int?) {
        guard let snap = MonitorModel.shared.snapshot else { return }
        send(.stats(snap), id: id)
    }

    private func restartStatsLoop() {
        statsTask?.cancel()
        let secs = max(1, interval)
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(secs))
                if Task.isCancelled { break }
                self?.sendStats(id: nil)
            }
        }
    }

    func sendPing() {
        lastPing = Date()
        send(.ping, id: rtt.pingSent(at: ProcessInfo.processInfo.systemUptime))
    }

    // MARK: Komutlar

    private func runCommand(_ action: PeerCommand, id: Int?) {
        let isteyen = es   // gec gelen yanit da yalniz isteyen ese gider
        let defaults = UserDefaults.standard
        func enabled(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        switch action {
        case .yenile:
            guard enabled(SettingsKey.cmdRefresh, true) else { return reply(action, .kapali, id, isteyen) }
            Task { [weak self] in
                let snap = await MonitorModel.shared.refreshNow()
                EsYonetici.shared.gonder(.stats(snap), es: isteyen, id: id)
                self?.reply(action, .tamam, id, isteyen)
            }
        case .kilitle:
            guard enabled(SettingsKey.cmdLock, false) else { return reply(action, .kapali, id, isteyen) }
            if MacStateMonitor.shared.locked { return reply(action, .tamam, id, isteyen) }   // zaten kilitli: tekrar kilitleme
            let cg = "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession"
            let (path, args) = FileManager.default.isExecutableFile(atPath: cg)
                ? (cg, ["-suspend"]) : ("/usr/bin/pmset", ["displaysleepnow"])
            run(path, args, action, id, isteyen)
        case .uyandir:
            guard enabled(SettingsKey.cmdWake, true) else { return reply(action, .kapali, id, isteyen) }
            run("/usr/bin/caffeinate", ["-u", "-t", "3"], action, id, isteyen)
        case .uyut:
            guard enabled(SettingsKey.cmdSleep, false) else { return reply(action, .kapali, id, isteyen) }
            // Uyku bildirimi (willSleep) baglanti koptuktan sonra gelebilir: telefon hemen "Uyandir"a gecsin diye once yolla.
            macDurumu(MacStateMonitor.shared.locked, MacStateMonitor.shared.screenOff, true)
            run("/usr/bin/pmset", ["sleepnow"], action, id, isteyen)
        }
    }

    private func reply(_ action: PeerCommand, _ result: PeerCommandResult, _ id: Int?, _ isteyen: Data?) {
        EsYonetici.shared.gonder(.cmdResult(eylem: action, sonuc: result), es: isteyen, id: id)
    }

    private func run(_ path: String, _ args: [String], _ action: PeerCommand, _ id: Int?, _ isteyen: Data?) {
        Task { [weak self] in
            let ok = await Task.detached { () -> Bool in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { return false }
                p.waitUntilExit()
                return p.terminationStatus == 0
            }.value
            self?.reply(action, ok ? .tamam : .hata, id, isteyen)
        }
    }
}
