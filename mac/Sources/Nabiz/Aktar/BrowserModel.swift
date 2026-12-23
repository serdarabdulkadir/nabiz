// Tarayicidan aktar modeli: oturum (QR + anahtar), tarayici izinleri, teklifler, etkinlik listesi, Mac -> tarayici gonderme.
// Ag ve protokol BrowserServer + NabizCore.BrowserHub'dadir; burada yalniz ana is parcacigindaki arayuz durumu tutulur.
// Protokol: docs/protokol.md bolum 14.
import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import UniformTypeIdentifiers
import NabizCore

extension SettingsKey {
    static let browserOn = "browser.on"              // Tarayicidan baglanmaya izin ver, varsayilan ACIK
    static let browserYerel = "browser.yerel"        // Yerel tarayici yolunu (47824, ayni Wi-Fi) goster, varsayilan KAPALI
    static let browserAuto = AktarOtoAyar.tarayiciAnahtar   // izinli tarayicidan dosyalari sormadan kabul, varsayilan ACIK (v2 anahtar)
    static let bulutSite = "bulut.site"              // bulut oda sitesi; bos ise BulutOda.varsayilanSite
}

/// Bulut oda sitesi (Cloudflare Workers, docs/protokol.md bolum 16). Deploy sonrasi varsayilan degistirilir;
/// gecici olarak `defaults write <paket> bulut.site https://...` ile de degistirilebilir.
enum BulutOda {
    static let varsayilanSite = "https://nabiz.nabiz-bulut-oda.workers.dev"
    static var siteURL: String {
        let s = UserDefaults.standard.string(forKey: SettingsKey.bulutSite)?.trimmingCharacters(in: .whitespaces) ?? ""
        return s.isEmpty ? varsayilanSite : s
    }
}

struct BrowserClientInfo: Identifiable, Equatable {
    let id: String   // tarayici kimligi (cid)
    var name: String
    var glyph: String
    var host: String?
    var state: BrowserHub.ClientState
}

struct BrowserActivity: Identifiable {
    let id: String   // aid ya da "send-<cid>-<fid>"
    let cid: String
    let yon: AktarYon
    var cihaz: String
    var baslik: String
    var toplam: Int64
    var bayt: Int64 = 0
    var hiz: Double = 0
    var durum: AktarDurum
    var konumlar: [URL] = []

    var oran: Double { toplam > 0 ? min(1, Double(bayt) / Double(toplam)) : (durum == .bitti ? 1 : 0) }
}

@MainActor @Observable
final class BrowserModel {
    static let shared = BrowserModel()

    private(set) var enabled = true
    /// Yerel ag adresi (ayni Wi-Fi; yedek yol).
    private(set) var linkURL: String?
    /// Bulut oda adresi (telefon baska agda olsa da calisir; varsayilan yol).
    private(set) var cloudURL: String?
    private(set) var cloudOnline = false
    private(set) var starting = false
    private(set) var clients: [BrowserClientInfo] = []
    private(set) var activity: [BrowserActivity] = []
    private(set) var notice: String?

    @ObservationIgnored private let server = BrowserServer()
    @ObservationIgnored private var hub: BrowserHub?
    @ObservationIgnored private var bulut: BulutOdaBaglanti?
    @ObservationIgnored private var bulutHub: BulutOdaHub?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var lastProgress: [String: (bytes: Int64, at: Date)] = [:]
    @ObservationIgnored private var offerFiles: [String: [AktarDosya]] = [:]

    static let maxActivity = 20

    static var autoAccept: Bool { AktarOtoAyar.oku().kabulEt(.tarayici) }

    var active: Bool { linkURL != nil || cloudURL != nil }

    static func isCloud(_ cid: String) -> Bool { cid.hasPrefix(BulutOdaHub.cidOnEk) }

    func start() {
        guard !started else { return }
        started = true
        refreshEnabled()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { BrowserModel.shared.refreshEnabled() }
        }
    }

    private func refreshEnabled() {
        let on = (UserDefaults.standard.object(forKey: SettingsKey.browserOn) as? Bool ?? true)
            && (UserDefaults.standard.object(forKey: SettingsKey.aktarOn) as? Bool ?? true)
        guard on != enabled else { return }
        enabled = on
        if !on { stopSession() }
    }

    // MARK: Oturum

    func startSession() {
        guard enabled, hub == nil, bulutHub == nil, !starting else { return }
        starting = true
        let cloud = startCloud()
        // Yerel yol (duz HTTP, ayni ag) yalniz ayarla: kapaliyken 47824 sunucusu hic acilmaz.
        guard UserDefaults.standard.object(forKey: SettingsKey.browserYerel) as? Bool ?? false else {
            starting = false
            if cloud { scheduleExpiryCheck() } else { showNotice(String(localized: "Bulut oda başlatılamadı")) }
            return
        }
        Task {
            let info = await NetworkAddresses.load()
            defer { starting = false }
            guard let ip = info.localIP else {
                if !cloud { showNotice(String(localized: "Yerel ağ adresi bulunamadı. Wi-Fi'ye bağlan.")) }
                if active { scheduleExpiryCheck() }
                return
            }
            let master = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            let sid = AktarHex.string((0..<8).map { _ in UInt8.random(in: 0...255) })
            let name = Host.current().localizedName ?? "Mac"
            let h = BrowserHub(master: master, sessionID: sid, macName: name,
                               destination: { AktarModel.folder },
                               autoAccept: { AktarOtoAyar.oku().kabulEt(.tarayici) },
                               hasSpace: { AktarModel.hasSpace($0, in: $1) },
                               onEvent: { ev in Task { @MainActor in BrowserModel.shared.handle(ev) } })
            let port: UInt16? = await withCheckedContinuation { cont in server.start(hub: h) { cont.resume(returning: $0) } }
            guard let port else {
                h.close()
                if !cloud { showNotice(String(localized: "Tarayıcı sunucusu başlatılamadı")) }
                if active { scheduleExpiryCheck() }
                return
            }
            hub = h
            linkURL = BrowserLink.url(host: ip, port: port, key: master, session: sid)
            scheduleExpiryCheck()
        }
    }

    /// Bulut oda: yeni oda + anahtar + host token, wss baglantisi oturum boyunca acik.
    private func startCloud() -> Bool {
        let site = BulutOda.siteURL
        let oda = BulutOdaLink.yeniOdaID(), token = BulutOdaLink.yeniToken()
        guard let ws = BulutOdaLink.hostWS(site: site, oda: oda) else { return false }
        let k = BulutOdaLink.rastgele(32)
        let b = BulutOdaBaglanti(url: ws, protokol: BulutOdaLink.hostProtokol(token: token))
        let name = Host.current().localizedName ?? "Mac"
        let h = BulutOdaHub(k: k, macName: name,
                            destination: { AktarModel.folder },
                            autoAccept: { AktarOtoAyar.oku().kabulEt(.tarayici) },
                            hasSpace: { AktarModel.hasSpace($0, in: $1) },
                            onEvent: { ev in Task { @MainActor in BrowserModel.shared.handle(ev) } },
                            gonder: { [weak b] d in b?.send(d) })
        b.onDurum = { on in Task { @MainActor in BrowserModel.shared.cloudOnline = on } }
        bulut = b
        bulutHub = h
        cloudOnline = false
        cloudURL = BulutOdaLink.sayfa(site: site, oda: oda, k: k)
        b.start(hub: h)
        return true
    }

    func stopSession() {
        expiryTask?.cancel(); expiryTask = nil
        let h = hub
        hub = nil
        if let h { server.queue.async { h.close() } }
        server.stop()
        linkURL = nil
        if let b = bulut, let bh = bulutHub { b.queue.async { bh.close() }; b.stop() }
        bulut = nil; bulutHub = nil
        cloudURL = nil; cloudOnline = false
        for c in clients { AlertCenter.shared.browserRemove(token: "c:" + c.id) }
        clients = []
        for i in activity.indices where activity[i].durum.etkin {
            AlertCenter.shared.browserRemove(token: "o:" + activity[i].id)
            activity[i].durum = .hata(String(localized: "Oturum bitti")); activity[i].hiz = 0
        }
        lastProgress = [:]; offerFiles = [:]
    }

    /// Yerel ve bulut yollarinin ikisi de suresi dolunca oturum biter.
    private func scheduleExpiryCheck() {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                let localDone = self.hub.map { $0.expiresAt < now } ?? true
                let cloudDone = self.bulutHub.map { $0.expiresAt < now } ?? true
                if localDone, cloudDone { self.stopSession(); return }
            }
        }
    }

    // MARK: Hub olaylari

    private func handle(_ ev: BrowserEvent) {
        guard hub != nil || bulutHub != nil else { return }
        switch ev {
        case .clientNew(let cid, let name, let glyph, let host):
            guard !clients.contains(where: { $0.id == cid }) else { return }
            clients.append(BrowserClientInfo(id: cid, name: name, glyph: glyph, host: host, state: .pending))
            AlertCenter.shared.browserNotify(token: "c:" + cid, title: String(localized: "Bu tarayıcıya izin ver?"),
                                             body: String(localized: "\(name)\(host.map { " (\($0))" } ?? "") Nabız Aktar'a bağlanmak istiyor"), permit: true)
        case .offer(let aid, let cid, let files, let auto):
            let name = clients.first { $0.id == cid }?.name ?? String(localized: "Tarayıcı")
            offerFiles[aid] = files
            let total = files.reduce(Int64(0)) { $0 + max(0, $1.boyut) }
            activity.insert(BrowserActivity(id: aid, cid: cid, yon: .gelen, cihaz: name, baslik: Self.title(files), toplam: total,
                                            durum: auto ? .suruyor : .onayBekliyor), at: 0)
            trim()
            if !auto {
                AlertCenter.shared.browserNotify(token: "o:" + aid, title: String(localized: "Nabız Aktar"),
                                                 body: String(localized: "\(name) \(AktarModel.describe(files)) göndermek istiyor"), permit: false)
            }
        case .progress(let aid, let bytes):
            updateProgress(id: aid, bytes: bytes)
        case .fileDone(let aid, _, let url):
            if let i = index(aid) { activity[i].konumlar.append(url) }
        case .offerDone(let aid, let failed):
            guard let i = index(aid) else { return }
            activity[i].hiz = 0
            lastProgress[aid] = nil
            if failed == 0 {
                activity[i].bayt = activity[i].toplam
                activity[i].durum = .bitti
                AlertCenter.shared.aktarInfo(title: String(localized: "Aktar: alındı"),
                                             body: String(localized: "\(activity[i].baslik) · \(AktarModel.folder.lastPathComponent) klasörüne kaydedildi"))
            } else {
                activity[i].durum = .hata(String(localized: "\(failed) dosya doğrulanamadı"))
            }
        case .sendProgress(let cid, let fid, let bytes):
            let id = "send-\(cid)-\(fid)"
            updateProgress(id: id, bytes: bytes)
        case .sendDone(let cid, let fid):
            let id = "send-\(cid)-\(fid)"
            guard let i = index(id) else { return }
            activity[i].bayt = activity[i].toplam; activity[i].hiz = 0; activity[i].durum = .bitti
            lastProgress[id] = nil
        case .clientGone(let cid):
            AlertCenter.shared.browserRemove(token: "c:" + cid)
            clients.removeAll { $0.id == cid }
        case .clientBack(let cid, let name, let glyph):
            guard !clients.contains(where: { $0.id == cid }) else { return }
            clients.append(BrowserClientInfo(id: cid, name: name, glyph: glyph, host: nil, state: .allowed))
        case .aborted(let id, let reason):
            guard let i = index(id), activity[i].durum.etkin else { return }
            AlertCenter.shared.browserRemove(token: "o:" + id)
            activity[i].durum = .hata(reason); activity[i].hiz = 0
            lastProgress[id] = nil
        case .ended:
            break
        }
    }

    private func updateProgress(id: String, bytes: Int64) {
        guard let i = index(id) else { return }
        let now = Date()
        if let last = lastProgress[id] {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0.25 {
                let inst = Double(max(0, bytes - last.bytes)) / dt
                activity[i].hiz = activity[i].hiz == 0 ? inst : activity[i].hiz * 0.6 + inst * 0.4
                lastProgress[id] = (bytes, now)
            }
        } else {
            lastProgress[id] = (bytes, now)
        }
        activity[i].bayt = bytes
        if activity[i].durum != .suruyor, activity[i].durum.etkin || activity[i].yon == .giden { activity[i].durum = .suruyor }
    }

    // MARK: Kullanici eylemleri

    func respondClient(_ cid: String, allow: Bool) {
        guard let i = clients.firstIndex(where: { $0.id == cid }), clients[i].state == .pending else { return }
        if Self.isCloud(cid) {
            guard let b = bulut, let bh = bulutHub else { return }
            b.queue.async { bh.allow(cid: cid, allow) }
        } else {
            guard let h = hub else { return }
            server.queue.async { h.allow(cid: cid, allow) }
        }
        AlertCenter.shared.browserRemove(token: "c:" + cid)
        if allow { clients[i].state = .allowed } else { clients.remove(at: i) }
    }

    func respondOffer(_ aid: String, accept: Bool) {
        guard let i = index(aid), activity[i].durum == .onayBekliyor else { return }
        let decide: (Bool) -> Void
        if Self.isCloud(activity[i].cid) {
            guard let b = bulut, let bh = bulutHub else { return }
            decide = { ok in b.queue.async { bh.decide(aid: aid, accept: ok) } }
        } else {
            guard let h = hub else { return }
            decide = { [server] ok in server.queue.async { h.decide(aid: aid, accept: ok) } }
        }
        AlertCenter.shared.browserRemove(token: "o:" + aid)
        if accept, !AktarModel.hasSpace(activity[i].toplam, in: AktarModel.folder) {
            showNotice(String(localized: "Diskte yer yok"))
            decide(false)
            activity.remove(at: i)
            return
        }
        decide(accept)
        if accept { activity[i].durum = .suruyor } else { activity.remove(at: i) }
    }

    /// Bildirim eylemi: "c:<cid>" izin, "o:<aid>" teklif.
    func respond(token: String, accept: Bool) {
        if token.hasPrefix("c:") { respondClient(String(token.dropFirst(2)), allow: accept) }
        else if token.hasPrefix("o:") { respondOffer(String(token.dropFirst(2)), accept: accept) }
    }

    func cancel(_ id: String) {
        guard let i = index(id), activity[i].durum.etkin else { return }
        if activity[i].durum == .onayBekliyor { respondOffer(id, accept: false); return }
        let a = activity[i]
        if Self.isCloud(a.cid), let b = bulut, let bh = bulutHub {
            if a.yon == .gelen { b.queue.async { bh.cancel(aid: id) } }
            else if let fid = Int(id.split(separator: "-").last ?? "") { b.queue.async { bh.cancelSend(cid: a.cid, fid: fid) } }
        }
        activity[i].durum = .hata(String(localized: "İptal edildi")); activity[i].hiz = 0
    }

    func remove(_ id: String) {
        guard let i = index(id), !activity[i].durum.etkin else { return }
        activity.remove(at: i)
    }

    /// "Unut": izin ve oturum silinir, bagliysa baglanti kapanir; ayni cihaz tekrar gelirse yeniden izin istenir.
    func forget(_ cid: String) {
        if Self.isCloud(cid) {
            if let b = bulut, let bh = bulutHub { b.queue.async { bh.forget(cid: cid) } }
        } else if let h = hub {
            server.queue.async { h.forget(cid: cid) }
        }
        AlertCenter.shared.browserRemove(token: "c:" + cid)
        for i in activity.indices where activity[i].cid == cid && activity[i].durum.etkin {
            AlertCenter.shared.browserRemove(token: "o:" + activity[i].id)
            activity[i].durum = .hata(String(localized: "Cihaz unutuldu")); activity[i].hiz = 0
            lastProgress[activity[i].id] = nil
        }
        clients.removeAll { $0.id == cid }
    }

    func forgetAll() {
        for c in clients { forget(c.id) }
    }

    /// Biten / basarisiz etkinlikleri sil (aktif olanlara dokunma).
    func clearFinished() {
        activity = AktarListe.temizle(activity) { $0.durum.etkin }
    }

    func disconnect(_ cid: String) {
        guard let i = clients.firstIndex(where: { $0.id == cid }) else { return }
        if Self.isCloud(cid) {
            guard let b = bulut, let bh = bulutHub else { return }
            b.queue.async { bh.allow(cid: cid, false) }
        } else {
            guard let h = hub else { return }
            server.queue.async { h.allow(cid: cid, false) }
        }
        clients.remove(at: i)
    }

    func copyLink(_ u: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u, forType: .string)
        showNotice(String(localized: "Bağlantı kopyalandı"))
    }

    func reveal(_ a: BrowserActivity) {
        let existing = a.konumlar.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.isEmpty { NSWorkspace.shared.open(AktarModel.folder) }
        else { NSWorkspace.shared.activateFileViewerSelecting(existing) }
    }

    /// Dosyalari bu tarayicinin "Gelen" listesine koy.
    func send(_ urls: [URL], to cid: String) {
        guard let client = clients.first(where: { $0.id == cid }), client.state == .allowed else {
            showNotice(String(localized: "Tarayıcı bağlı değil")); return
        }
        let publish: @Sendable ([(url: URL, ad: String, tur: String, boyut: UInt64, degisme: Int64?)]) -> [Int]
        let queue: DispatchQueue
        if Self.isCloud(cid) {
            guard let b = bulut, let bh = bulutHub else { showNotice(String(localized: "Tarayıcı bağlı değil")); return }
            publish = { bh.publish(cid: cid, files: $0) }; queue = b.queue
        } else {
            guard let h = hub else { showNotice(String(localized: "Tarayıcı bağlı değil")); return }
            publish = { h.publish(cid: cid, files: $0) }; queue = server.queue
        }
        var metas: [(url: URL, ad: String, tur: String, boyut: UInt64, degisme: Int64?)] = []
        var skipped = 0
        for url in urls {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey])
            guard v?.isDirectory != true, let size = v?.fileSize else { skipped += 1; continue }
            let mime = v?.contentType?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? AktarDosya.bilinmeyenTur
            metas.append((url, url.lastPathComponent, mime, UInt64(size),
                          v?.contentModificationDate.map { Int64($0.timeIntervalSince1970) }))
        }
        guard !metas.isEmpty else { showNotice(String(localized: "Klasörler gönderilemez, dosya seç")); return }
        if skipped > 0 { showNotice(String(localized: "\(skipped) klasör atlandı")) }
        let list = metas
        queue.async {
            let ids = publish(list)
            Task { @MainActor in
                for (m, fid) in zip(list, ids) {
                    BrowserModel.shared.activity.insert(
                        BrowserActivity(id: "send-\(cid)-\(fid)", cid: cid, yon: .giden, cihaz: client.name, baslik: m.ad,
                                        toplam: Int64(m.boyut), durum: .baglaniyor), at: 0)
                }
                BrowserModel.shared.trim()
            }
        }
    }

    func pickFiles(for cid: String) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.prompt = String(localized: "Gönder")
        NSApp.activate(ignoringOtherApps: true)
        p.begin { resp in
            guard resp == .OK else { return }
            let urls = p.urls
            Task { @MainActor in BrowserModel.shared.send(urls, to: cid) }
        }
    }

    // MARK: Yardimcilar

    private func index(_ id: String) -> Int? { activity.firstIndex { $0.id == id } }

    private func trim() {
        var finished = 0
        activity.removeAll { a in
            guard !a.durum.etkin else { return false }
            finished += 1
            return finished > Self.maxActivity
        }
    }

    private func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private static func title(_ files: [AktarDosya]) -> String { files.count == 1 ? files[0].ad : String(localized: "\(files.count) dosya") }

    /// QR kod (CoreImage CIQRCodeGenerator), keskin pikseller icin tamsayi olcek.
    static func qrImage(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
