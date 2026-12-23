// LocalSend modeli: kesif listesi, sunucu (gelen teklifler), gonderim, ayar. Kayitlar AktarModel.records'a ("ls-" kimlikli) yazilir,
// boylece ilerleme / MB/sn / Kabul et - Reddet mevcut Aktar satirlariyla ayni gorunur. Protokol: docs/protokol.md bolum 15.
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NabizCore

extension SettingsKey {
    static let localSendOn = "localsend.on"                 // LocalSend cihazlariyla paylas, varsayilan ACIK
    static let localSendFingerprint = "localsend.fingerprint"   // yalniz sertifikasiz (http) durumda: rastgele 32 hex
    static let localSendEncryptedOnly = "localsend.encryptedOnly"   // ESKI (varsayilan KAPALI idi); artik okunmaz
    static let localSendSifreliYalniz = "localsend.sifreliYalniz"  // yalniz sifreli baglanti kabul et, varsayilan ACIK

    /// Yeni anahtar: eski "kapali" kaydi yeni varsayilani (ACIK) ezmez.
    static var localSendSifreliAcik: Bool {
        UserDefaults.standard.object(forKey: localSendSifreliYalniz) as? Bool ?? true
    }
}

/// Sunucu kuyrugundan ana is parcacigina olay koprusu.
private final class LsEventBridge: LsReceiveEvents, @unchecked Sendable {
    func ask(sessionId: String, sender: LsInfo, ip: String, files: [AktarDosya]) {
        Task { @MainActor in LocalSendModel.shared.onAsk(sessionId, sender, files) }
    }
    func progress(sessionId: String, bytes: Int64) {
        Task { @MainActor in LocalSendModel.shared.onProgress(sessionId, bytes) }
    }
    func fileDone(sessionId: String, fid: Int, url: URL) {
        Task { @MainActor in LocalSendModel.shared.onFileDone(sessionId, url) }
    }
    func finished(sessionId: String, end: LsEnd, detail: String?) {
        Task { @MainActor in LocalSendModel.shared.onFinished(sessionId, end, detail) }
    }
}

@MainActor @Observable
final class LocalSendModel {
    static let shared = LocalSendModel()
    nonisolated static let idPrefix = "ls-"

    private(set) var enabled = false
    private(set) var devices: [LsDevice] = []

    @ObservationIgnored private let server = LsServer(requiresEncryption: {
        SettingsKey.localSendSifreliAcik
    })
    /// Duyurulan bilgimiz; sertifika hazirlanip ag baslayana dek nil.
    @ObservationIgnored private var own: LsInfo?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var discovery: LsDiscovery?
    @ObservationIgnored private var list = LsDeviceList(selfFingerprint: "")
    @ObservationIgnored private var started = false
    @ObservationIgnored private var tick: Task<Void, Never>?
    @ObservationIgnored private var offerTimers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var jobs: [String: LsSendJob] = [:]
    @ObservationIgnored private var jobTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastProgress: [String: (bytes: Int64, at: Date)] = [:]

    private var aktar: AktarModel { AktarModel.shared }

    /// Arayuze verilen liste: aktif Nabiz oturumundaki esin LocalSend girdisi gizlenir.
    var visibleDevices: [LsDevice] {
        let ph = PhoneModel.shared
        let peer = ph.isConnected ? LsPeer(id: ph.phoneDeviceId, ip: ph.phoneHost, alias: ph.phoneName) : nil
        return LsVisible.filter(devices, peer: peer, normalize: aktarNormalizeHost)
    }

    // MARK: Kimlik

    /// Sertifika uretilemezse (http) kullanilan kalici rastgele parmak izi.
    private static var fallbackFingerprint: String {
        if let f = UserDefaults.standard.string(forKey: SettingsKey.localSendFingerprint), f.count == 32 { return f }
        let f = LsFingerprint.randomID()
        UserDefaults.standard.set(f, forKey: SettingsKey.localSendFingerprint)
        return f
    }

    nonisolated static func ownInfo(alias: String, fingerprint: String, protocol proto: String) -> LsInfo {
        LsInfo(alias: alias, fingerprint: fingerprint, deviceModel: "Mac", deviceType: "desktop", protocol: proto,
               nabizId: PeerStore().deviceId())
    }

    // MARK: Yasam dongusu

    func start() {
        guard !started else { return }
        started = true
        refreshEnabled()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LocalSendModel.shared.refreshEnabled() }
        }
    }

    private func refreshEnabled() {
        let on = (UserDefaults.standard.object(forKey: SettingsKey.localSendOn) as? Bool ?? true)
            && (UserDefaults.standard.object(forKey: SettingsKey.aktarOn) as? Bool ?? true)
        guard on != enabled else { return }
        enabled = on
        on ? activate() : deactivate()
    }

    private func activate() {
        generation += 1
        let current = generation
        // Sertifika (ilk acilista openssl) ana is parcacigi disinda hazirlanir; ag sonra baslar.
        Task { [weak self] in
            let identity = await LsIdentityStore.loadOrCreateAsync(directory: LsIdentityStore.defaultDirectory)
            guard let self, self.enabled, self.generation == current else { return }
            self.startNetwork(identity)
        }
        tick = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                if self.list.prune(now: Date()) { self.devices = self.list.snapshot }
                let srv = self.server
                srv.queue.async { srv.core?.reap() }
            }
        }
    }

    /// `identity` nil: sertifika yok, duz HTTP ve rastgele parmak izi.
    private func startNetwork(_ identity: LsIdentity?) {
        let alias = Host.current().localizedName ?? "Mac"
        let info = Self.ownInfo(alias: alias, fingerprint: identity?.fingerprint ?? Self.fallbackFingerprint,
                                protocol: identity == nil ? "http" : "https")
        own = info
        list = LsDeviceList(selfFingerprint: info.fingerprint)
        if identity == nil {
            aktar.externalNotice(SettingsKey.localSendSifreliAcik
                ? String(localized: "LocalSend sertifikası hazırlanamadı; yalnız şifreli açık olduğu için gelen istekler reddedilir")
                : String(localized: "LocalSend sertifikası hazırlanamadı, bağlantılar şifresiz"))
        }
        let core = LsReceiverCore(
            selfInfo: { info },
            destination: { AktarModel.folder },
            hasSpace: { AktarModel.hasSpace($0, in: $1) },
            events: LsEventBridge(),
            onRegister: { remote, ip in Task { @MainActor in LocalSendModel.shared.deviceSeen(remote, ip: ip) } })
        server.start(core: core, identity: identity) { port in
            Task { @MainActor in
                if port == nil { AktarModel.shared.externalNotice(String(localized: "LocalSend için 53317 portu kullanılamıyor (başka bir LocalSend açık olabilir)")) }
            }
        }
        let d = LsDiscovery(selfInfo: { info }, onDevice: { remote, ip, announce in
            Task { @MainActor in LocalSendModel.shared.discovered(remote, ip: ip, announce: announce) }
        })
        if !d.start() {
            aktar.externalNotice(String(localized: "LocalSend keşfi başlatılamadı (UDP 53317 kullanımda)"))
        }
        discovery = d
    }

    private func deactivate() {
        generation += 1
        own = nil
        tick?.cancel(); tick = nil
        discovery?.stop(); discovery = nil
        server.stop()       // acik oturum core.shutdown ile iptal edilir; kayitlar olaylarla guncellenir
        list.clear(); devices = []
        for (id, job) in jobs { job.cancel(); jobTasks[id]?.cancel() }
        jobs = [:]; jobTasks = [:]
        for t in offerTimers.values { t.cancel() }
        offerTimers = [:]
        for r in aktar.records where r.localSend && r.durum.etkin {
            AlertCenter.shared.aktarRemoveOffer(aid: r.id)
            aktar.externalUpdate(r.id) { $0.durum = .hata(String(localized: "LocalSend kapatıldı")); $0.hiz = 0 }
        }
    }

    // MARK: Kesif

    private func deviceSeen(_ info: LsInfo, ip: String) {
        guard enabled else { return }
        list.seen(info, ip: ip, now: Date())
        devices = list.snapshot
    }

    private func discovered(_ info: LsInfo, ip: String, announce: Bool) {
        guard enabled else { return }
        deviceSeen(info, ip: ip)
        guard announce, let own, let dev = list[info.fingerprint] else { return }
        let d = discovery
        Task.detached {
            if await LsHTTP.register(to: dev, own: own) == false { d?.announceReply() }
        }
    }

    /// Panel acilinca / "yeniden ara".
    func refresh() { discovery?.announceNow() }

    // MARK: Gelen (sunucu olaylari)

    fileprivate func onAsk(_ sid: String, _ sender: LsInfo, _ files: [AktarDosya]) {
        let id = Self.idPrefix + sid
        guard enabled else { decideOnQueue(sid, accept: false); return }
        let total = files.reduce(Int64(0)) { $0 + max(0, $1.boyut) }
        aktar.externalInsert(AktarKayit(id: id, yon: .gelen, cihaz: sender.alias, dosyalar: files, toplam: total,
                                        durum: .onayBekliyor, localSend: true))
        if AktarOtoAyar.oku().kabulEt(.localSend) { respond(id, accept: true); return }
        AlertCenter.shared.aktarOffer(aid: id, body: String(localized: "\(sender.alias) \(AktarModel.describe(files)) göndermek istiyor (LocalSend)"))
        offerTimers[id]?.cancel()
        offerTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AktarModel.offerTimeout))
            guard !Task.isCancelled else { return }
            self?.respond(id, accept: false)
        }
    }

    fileprivate func onProgress(_ sid: String, _ bytes: Int64) {
        let id = Self.idPrefix + sid
        let now = Date()
        var hiz: Double?
        if let last = lastProgress[id] {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0.25 { hiz = Double(max(0, bytes - last.bytes)) / dt; lastProgress[id] = (bytes, now) }
        } else {
            lastProgress[id] = (bytes, now)
        }
        aktar.externalUpdate(id) { r in
            guard r.durum.etkin else { return }
            if let h = hiz { r.hiz = r.hiz == 0 ? h : r.hiz * 0.6 + h * 0.4 }
            r.bayt = bytes
            if r.durum != .suruyor { r.durum = .suruyor }
        }
    }

    fileprivate func onFileDone(_ sid: String, _ url: URL) {
        aktar.externalUpdate(Self.idPrefix + sid) { $0.konumlar.append(url) }
    }

    fileprivate func onFinished(_ sid: String, _ end: LsEnd, _ detail: String?) {
        let id = Self.idPrefix + sid
        offerTimers[id]?.cancel(); offerTimers[id] = nil
        lastProgress[id] = nil
        AlertCenter.shared.aktarRemoveOffer(aid: id)
        guard let r = aktar.externalRecord(id), r.durum.etkin else { return }
        switch end {
        case .done:
            aktar.externalUpdate(id) { $0.bayt = $0.toplam; $0.hiz = 0; $0.durum = .bitti }
            AlertCenter.shared.aktarInfo(title: String(localized: "Aktar: alındı"),
                                         body: String(localized: "\(r.baslik) · \(AktarModel.folder.lastPathComponent) klasörüne kaydedildi"))
        case .cancelled where r.durum == .onayBekliyor:
            aktar.externalRemove(id)
        case .cancelled:
            aktar.externalUpdate(id) { $0.hiz = 0; $0.durum = .hata(detail ?? String(localized: "İptal edildi")) }
        case .failed:
            aktar.externalUpdate(id) { $0.hiz = 0; $0.durum = .hata(detail ?? String(localized: "Alınamadı")) }
        }
    }

    // MARK: Kullanici eylemleri (AktarModel yonlendirir)

    func respond(_ id: String, accept: Bool) {
        guard let r = aktar.externalRecord(id), r.localSend, r.durum == .onayBekliyor else { return }
        let sid = String(id.dropFirst(Self.idPrefix.count))
        offerTimers[id]?.cancel(); offerTimers[id] = nil
        AlertCenter.shared.aktarRemoveOffer(aid: id)
        guard accept else {
            aktar.externalRemove(id)
            decideOnQueue(sid, accept: false)
            return
        }
        guard AktarModel.hasSpace(r.toplam, in: AktarModel.folder) else {
            aktar.externalRemove(id)
            decideOnQueue(sid, accept: false)
            aktar.externalNotice(String(localized: "Diskte yer yok"))
            return
        }
        try? FileManager.default.createDirectory(at: AktarModel.folder, withIntermediateDirectories: true)
        aktar.externalUpdate(id) { $0.durum = .baglaniyor; $0.baslangic = Date() }
        decideOnQueue(sid, accept: true)
    }

    private func decideOnQueue(_ sid: String, accept: Bool) {
        let s = server
        s.queue.async { s.core?.decide(sessionId: sid, accept: accept) }
    }

    func cancel(_ id: String) {
        guard let r = aktar.externalRecord(id), r.localSend, r.durum.etkin else { return }
        if r.durum == .onayBekliyor { respond(id, accept: false); return }
        if r.yon == .gelen {
            let sid = String(id.dropFirst(Self.idPrefix.count))
            let s = server
            s.queue.async { s.core?.cancelByUser(sessionId: sid) }
            aktar.externalUpdate(id) { $0.durum = .hata(String(localized: "İptal edildi")); $0.hiz = 0 }
        } else {
            jobs[id]?.cancel(); jobTasks[id]?.cancel()
            aktar.externalUpdate(id) { $0.durum = .hata(String(localized: "İptal edildi")); $0.hiz = 0 }
        }
    }

    // MARK: Giden

    func send(_ urls: [URL], to deviceID: String) {
        guard enabled else { aktar.externalNotice(String(localized: "LocalSend kapalı. Ayarlar > Aktar bölümünden aç.")); return }
        guard let own, let dev = list[deviceID] else { aktar.externalNotice(String(localized: "Cihaz artık görünmüyor")); return }
        var items: [LsSendItem] = []
        var skipped = 0
        for url in urls {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey])
            guard v?.isDirectory != true, let size = v?.fileSize, items.count < AktarTeklif.enFazlaDosya else { skipped += 1; continue }
            let mime = v?.contentType?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? AktarDosya.bilinmeyenTur
            items.append(LsSendItem(fid: items.count, url: url, ad: url.lastPathComponent, boyut: Int64(size), tur: mime,
                                    degisme: v?.contentModificationDate.map { Int64($0.timeIntervalSince1970) }))
        }
        guard !items.isEmpty else { aktar.externalNotice(String(localized: "Klasörler gönderilemez, dosya seç")); return }
        if skipped > 0 { aktar.externalNotice(String(localized: "\(skipped) klasör atlandı")) }
        let id = Self.idPrefix + UUID().uuidString.lowercased()
        let files = items.map { AktarDosya(fid: $0.fid, ad: $0.ad, boyut: $0.boyut, tur: $0.tur, degisme: $0.degisme) }
        let total = items.reduce(Int64(0)) { $0 + $1.boyut }
        var rec = AktarKayit(id: id, yon: .giden, cihaz: dev.alias, dosyalar: files, toplam: total,
                             durum: .yanitBekleniyor, localSend: true)
        rec.kaynaklar = Dictionary(uniqueKeysWithValues: items.map { ($0.fid, $0.url) })
        rec.konumlar = items.map(\.url)
        aktar.externalInsert(rec)
        let job = LsSendJob(own: own, device: dev, items: items,
                            onAccepted: { Task { @MainActor in LocalSendModel.shared.sendAccepted(id) } },
                            onProgress: { b in Task { @MainActor in LocalSendModel.shared.onProgress(String(id.dropFirst(Self.idPrefix.count)), b) } })
        jobs[id] = job
        jobTasks[id] = Task { [weak self] in
            let result = await job.run()
            self?.sendFinished(id, result)
        }
    }

    private func sendAccepted(_ id: String) {
        aktar.externalUpdate(id) { if $0.durum == .yanitBekleniyor { $0.durum = .baglaniyor; $0.baslangic = Date() } }
    }

    private func sendFinished(_ id: String, _ result: LsSendResult) {
        jobs[id] = nil; jobTasks[id] = nil
        lastProgress[id] = nil
        guard let r = aktar.externalRecord(id), r.durum.etkin else { return }
        aktar.externalUpdate(id) { rec in
            rec.hiz = 0
            switch result {
            case .done: rec.bayt = rec.toplam; rec.durum = .bitti
            case .rejected: rec.durum = .hata(String(localized: "Cihaz reddetti"))
            case .busy: rec.durum = .hata(String(localized: "Cihaz meşgul, sonra dene"))
            case .pinRequired: rec.durum = .hata(String(localized: "Cihaz PIN istiyor (desteklenmiyor)"))
            case .cancelled: rec.durum = .hata(String(localized: "İptal edildi"))
            case .failed(let m): rec.durum = .hata(m)
            }
        }
    }

    func pickFiles(for deviceID: String) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.prompt = String(localized: "Gönder")
        NSApp.activate(ignoringOtherApps: true)
        p.begin { resp in
            guard resp == .OK else { return }
            let urls = p.urls
            Task { @MainActor in LocalSendModel.shared.send(urls, to: deviceID) }
        }
    }
}
