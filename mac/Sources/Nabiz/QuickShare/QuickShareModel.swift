// Quick Share alma modeli: Android'in yerlesik "Paylas > Quick Share" menusunden (telefonda Nabiz olmadan) gelen
// paylasimlar. Kayitlar AktarModel.records'a ("qs-" kimlikli) yazilir; teklif bildirimi + panelde Kabul et / Reddet,
// gonderenin ekranindaki 4 haneli PIN teklifte gosterilir. Yalniz alma, yalniz ayni Wi-Fi. Protokol: docs/protokol.md bolum 20.
import SwiftUI
import AppKit
import NabizCore

extension SettingsKey {
    static let quickShareOn = "quickshare.on"   // Quick Share ile alma, varsayilan ACIK
}

@MainActor
final class QuickShareModel {
    static let shared = QuickShareModel()
    nonisolated static let idPrefix = "qs-"

    private(set) var enabled = false
    private var started = false
    private var server: QuickShareServer?
    private var offerTimers: [String: Task<Void, Never>] = [:]
    private var lastProgress: [String: (bytes: Int64, at: Date)] = [:]

    private var aktar: AktarModel { AktarModel.shared }

    func start() {
        guard !started else { return }
        started = true
        refreshEnabled()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { QuickShareModel.shared.refreshEnabled() }
        }
    }

    private func refreshEnabled() {
        let d = UserDefaults.standard
        let on = (d.object(forKey: SettingsKey.quickShareOn) as? Bool ?? true) && (d.object(forKey: SettingsKey.aktarOn) as? Bool ?? true)
        guard on != enabled else { return }
        enabled = on
        on ? activate() : deactivate()
    }

    private func activate() {
        let s = QuickShareServer()
        server = s
        let events = QuickShareServer.Events(
            offer: { sid, o in Task { @MainActor in QuickShareModel.shared.onOffer(sid, o) } },
            progress: { sid, b in Task { @MainActor in QuickShareModel.shared.onProgress(sid, b) } },
            fileDone: { sid, u in Task { @MainActor in QuickShareModel.shared.onFileDone(sid, u) } },
            text: { sid, m, t in Task { @MainActor in QuickShareModel.shared.onText(sid, m, t) } },
            end: { sid, e in Task { @MainActor in QuickShareModel.shared.onEnd(sid, e) } },
            listenFailed: { msg in Task { @MainActor in AktarModel.shared.externalNotice(msg) } })
        s.start(deviceName: Host.current().localizedName ?? "Mac", events: events)
    }

    private func deactivate() {
        server?.stop(); server = nil
        for t in offerTimers.values { t.cancel() }
        offerTimers = [:]
        for r in aktar.records where r.quickShare && r.durum.etkin {
            AlertCenter.shared.aktarRemoveOffer(aid: r.id)
            aktar.externalUpdate(r.id) { $0.durum = .hata(String(localized: "Quick Share kapatıldı")); $0.hiz = 0 }
        }
    }

    // MARK: Sunucu olaylari

    private func onOffer(_ sid: String, _ o: QSOffer) {
        let id = Self.idPrefix + sid
        guard enabled else { server?.decide(sid, accept: false, destination: nil); return }
        var files = o.files.enumerated().map { i, f in
            AktarDosya(fid: i, ad: f.name, boyut: max(0, f.size), tur: f.mimeType, degisme: nil)
        }
        for (i, t) in o.texts.enumerated() {
            let ad = t.title.isEmpty ? (t.isURL ? String(localized: "Bağlantı") : String(localized: "Metin")) : t.title
            files.append(AktarDosya(fid: o.files.count + i, ad: ad, boyut: max(0, t.size), tur: "text/plain", degisme: nil))
        }
        var r = AktarKayit(id: id, yon: .gelen, cihaz: "\(o.senderName) (PIN \(o.pin))", dosyalar: files,
                           toplam: o.total, durum: .onayBekliyor)
        r.quickShare = true
        r.pin = o.pin
        aktar.externalInsert(r)
        let what: String
        if o.files.isEmpty {
            what = o.texts.count == 1 && o.texts[0].isURL ? String(localized: "bir bağlantı (kabul edersen açılır)") : String(localized: "metin (kabul edersen panoya kopyalanır)")
        } else {
            what = AktarModel.describe(Array(files.prefix(o.files.count)))
        }
        if AktarOtoAyar.oku().kabulEt(.quickShare) { respond(id, accept: true, timedOut: false); return }
        AlertCenter.shared.aktarOffer(aid: id, body: String(localized: "\(o.senderName) \(what) göndermek istiyor (Quick Share · PIN \(o.pin))"))
        offerTimers[id]?.cancel()
        offerTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AktarModel.offerTimeout))
            guard !Task.isCancelled else { return }
            self?.respond(id, accept: false, timedOut: true)
        }
    }

    private func onProgress(_ sid: String, _ bytes: Int64) {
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

    private func onFileDone(_ sid: String, _ url: URL) {
        aktar.externalUpdate(Self.idPrefix + sid) { $0.konumlar.append(url) }
    }

    /// Metin panoya kopyalanir; tek baglanti ise kullanici kabul ettigi icin tarayicida da acilir.
    private func onText(_ sid: String, _ meta: QSTextMeta, _ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        if meta.isURL, let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            NSWorkspace.shared.open(u)
            AlertCenter.shared.aktarInfo(title: String(localized: "Quick Share: bağlantı açıldı"), body: u.absoluteString)
        } else {
            AlertCenter.shared.aktarInfo(title: String(localized: "Quick Share: metin panoya kopyalandı"), body: String(text.prefix(120)))
        }
    }

    private func onEnd(_ sid: String, _ end: QSEnd) {
        let id = Self.idPrefix + sid
        offerTimers[id]?.cancel(); offerTimers[id] = nil
        lastProgress[id] = nil
        AlertCenter.shared.aktarRemoveOffer(aid: id)
        guard let r = aktar.externalRecord(id), r.durum.etkin else { return }
        switch end {
        case .done:
            aktar.externalUpdate(id) { $0.bayt = $0.toplam; $0.hiz = 0; $0.durum = .bitti }
            if !r.konumlar.isEmpty || r.dosyalar.contains(where: { $0.tur != "text/plain" }) {
                AlertCenter.shared.aktarInfo(title: String(localized: "Aktar: alındı"),
                                             body: String(localized: "\(r.baslik) · \(AktarModel.folder.lastPathComponent) klasörüne kaydedildi"))
            }
        case .rejected where r.durum == .onayBekliyor, .cancelledByPeer where r.durum == .onayBekliyor:
            aktar.externalRemove(id)
        case .rejected:
            aktar.externalUpdate(id) { $0.hiz = 0; $0.durum = .hata(String(localized: "Reddedildi")) }
        case .cancelledByPeer:
            aktar.externalUpdate(id) { $0.hiz = 0; $0.durum = .hata(String(localized: "Gönderen iptal etti")) }
        case .failed(let why):
            if r.durum == .onayBekliyor { aktar.externalRemove(id) }
            else { aktar.externalUpdate(id) { $0.hiz = 0; $0.durum = .hata(why) } }
        }
    }

    // MARK: Kullanici eylemleri (AktarModel yonlendirir)

    func respond(_ id: String, accept: Bool) { respond(id, accept: accept, timedOut: false) }

    private func respond(_ id: String, accept: Bool, timedOut: Bool) {
        guard let r = aktar.externalRecord(id), r.quickShare, r.durum == .onayBekliyor else { return }
        let sid = String(id.dropFirst(Self.idPrefix.count))
        offerTimers[id]?.cancel(); offerTimers[id] = nil
        AlertCenter.shared.aktarRemoveOffer(aid: id)
        guard accept else {
            aktar.externalRemove(id)
            server?.decide(sid, accept: false, destination: nil, status: timedOut ? QSShareStatus.timedOut : QSShareStatus.reject)
            return
        }
        let folder = AktarModel.folder
        guard AktarModel.hasSpace(r.toplam, in: folder) else {
            aktar.externalRemove(id)
            server?.decide(sid, accept: false, destination: nil, status: QSShareStatus.notEnoughSpace)
            aktar.externalNotice(String(localized: "Diskte yer yok"))
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        aktar.externalUpdate(id) { $0.durum = .baglaniyor; $0.baslangic = Date() }
        server?.decide(sid, accept: true, destination: folder)
    }

    func cancel(_ id: String) {
        guard let r = aktar.externalRecord(id), r.quickShare, r.durum.etkin else { return }
        if r.durum == .onayBekliyor { respond(id, accept: false); return }
        server?.cancel(String(id.dropFirst(Self.idPrefix.count)))
        aktar.externalUpdate(id) { $0.durum = .hata(String(localized: "İptal edildi")); $0.hiz = 0 }
    }
}
