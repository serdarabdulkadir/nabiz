// Aktar modeli: kontrol mesajlari (aktar.*), 47823 dinleyici, aktarim kayitlari ve ayarlar.
// Veri tasima AktarEngine'dedir (ozel kuyruk); burada yalniz ana is parcacigindaki durum tutulur.
// Protokol: docs/protokol.md bolum 13.
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NabizCore

extension SettingsKey {
    static let aktarOn = "aktar.on"               // Aktar'i ac, varsayilan acik
    static let aktarAuto = AktarOtoAyar.telefonAnahtar   // eslesmis telefondan sormadan kabul, varsayilan ACIK (v2 anahtar)
    static let aktarAutoUnknown = AktarOtoAyar.taniyanmayanAnahtar   // LocalSend / Quick Share yabanci cihaz, varsayilan KAPALI
    static let aktarFolder = "aktar.folder"       // kayit konumu (yol); yoksa ~/Downloads/Nabız
}

enum AktarYon: Sendable { case gelen, giden }

enum AktarDurum: Equatable {
    case onayBekliyor        // gelen: kullanici karari bekleniyor
    case yanitBekleniyor     // giden: telefon henuz yanitlamadi
    case baglaniyor          // kabul edildi, veri baglantisi bekleniyor
    case suruyor
    case kesildi             // baglanti koptu, 10 dk icinde surebilir
    case bitti
    case hata(String)

    var etkin: Bool {
        switch self {
        case .bitti, .hata: false
        default: true
        }
    }
}

struct AktarKayit: Identifiable {
    let id: String   // aid
    /// Teklifin geldigi / gittigi es (acik anahtar); LocalSend / Quick Share kayitlarinda nil.
    var es: Data? = nil
    let yon: AktarYon
    var cihaz: String
    var dosyalar: [AktarDosya]
    var toplam: Int64
    var bayt: Int64 = 0
    var hiz: Double = 0   // bayt/sn
    var durum: AktarDurum
    var baslangic = Date()
    /// Gelen: kaydedilen dosyalar; giden: kaynak dosyalar (Finder'da goster).
    var konumlar: [URL] = []
    var kaynaklar: [Int: URL] = [:]
    /// LocalSend kaydi (id "ls-..."): kontrol LocalSendModel'dedir, telefon kanali kullanilmaz.
    var localSend = false
    /// Quick Share kaydi (id "qs-..."): kontrol QuickShareModel'dedir, telefon kanali kullanilmaz.
    var quickShare = false
    /// Quick Share 4 haneli PIN (baloncukta gosterilir).
    var pin: String?
    /// Foto yedegi (oto:"yedek"): hedef yedek klasoru altinda YYYY/MM.
    var yedek = false
    /// Alicida zaten var, atlanan fid'ler.
    var atlanan: Set<Int> = []

    var baslik: String { dosyalar.count == 1 ? dosyalar[0].ad : String(localized: "\(dosyalar.count) dosya") }
    var oran: Double { toplam > 0 ? min(1, Double(bayt) / Double(toplam)) : (durum == .bitti ? 1 : 0) }
}

@MainActor @Observable
final class AktarModel {
    static let shared = AktarModel()

    private(set) var enabled = true
    private(set) var records: [AktarKayit] = []
    /// Kullaniciya kisa uyari (panelde birkac sn gorunur).
    private(set) var notice: String?
    /// Son aktarimlar listesi genisletildi mi ("Tumunu goster").
    var showAll = false

    @ObservationIgnored private var listener: AktarListener?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var conns: [String: AktarConnection] = [:]
    @ObservationIgnored private var tokens: [String: UUID] = [:]
    @ObservationIgnored private var completed: [String: [Int: URL]] = [:]
    @ObservationIgnored private var expiry: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastProgress: [String: (bytes: Int64, at: Date)] = [:]
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    static let maxRecords = 20
    static let offerTimeout: TimeInterval = 120
    static let resumeWindow: TimeInterval = 600

    // MARK: Ayarlar

    /// Kayit kokunun klasoru: yedek ise yedek klasoru, degilse Aktar konumu.
    nonisolated static func kok(yedek: Bool) -> URL { yedek ? YedekAyar.klasor : folder }

    static var autoAyar: AktarOtoAyar { AktarOtoAyar.oku() }

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Nabız", isDirectory: true)
    }

    nonisolated static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: SettingsKey.aktarFolder), !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return defaultFolder
    }

    // MARK: Yasam dongusu

    func start() {
        guard !started else { return }
        started = true
        refreshEnabled()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AktarModel.shared.refreshEnabled() }
        }
        QuickShareModel.shared.start()
        AktarBubbleController.shared.start()
    }

    private func refreshEnabled() {
        let on = UserDefaults.standard.object(forKey: SettingsKey.aktarOn) as? Bool ?? true
        guard on != enabled || (on && listener == nil) else { return }
        enabled = on
        if on {
            let l = AktarListener(authorizer: { aid, host, conn in AktarModel.shared.authorize(aid: aid, host: host, conn: conn) },
                                  gate: { host in AktarModel.shared.veriBaglantisiKabul(host: host) })
            listener = l
            l.start()
        } else {
            listener?.stop(); listener = nil
            for r in records where r.durum.etkin && !r.localSend && !r.quickShare { abort(r.id, notifyPeer: true, reason: String(localized: "Aktar kapatıldı")) }
        }
    }

    /// Uzak oda: ilk mesaji `aktar.baglan` olan sanal akis (docs/protokol.md bolum 17.4). Aktar kapaliysa kapatilir.
    func uzakAktarKabul(_ akis: UzakAkis, es: Data) {
        guard enabled, let l = listener else { akis.kapat(); return }
        l.sanalKabul(akis) { aid, host, conn in AktarModel.shared.authorize(aid: aid, host: host, conn: conn, oda: es) }
    }

    // MARK: Veri baglantisi yetkisi

    /// `oda`: veri akisi uzak odadan geldiyse o odanin esi.
    private func authorize(aid: String, host: String?, conn: AktarConnection, oda: Data? = nil) -> AktarJob? {
        guard enabled, let i = index(aid), let es = records[i].es, oda == nil || oda == es,
              let peer = EsYonetici.shared.oturum(es), let km = peer.aktarKeyMaterial else { return nil }
        let r = records[i]
        switch r.durum {
        case .baglaniyor, .suruyor, .kesildi: break
        default: return nil
        }
        guard Self.sameDevice(host, peer.aktarPeerHost) else { return nil }
        if let old = conns[aid] { old.cancel(deleteParts: false) }
        conns[aid] = conn
        let token = UUID()
        tokens[aid] = token
        expiry[aid]?.cancel(); expiry[aid] = nil
        lastProgress[aid] = nil
        records[i].durum = .suruyor
        let kok = Self.kok(yedek: r.yedek)
        var job = AktarJob(
            aid: aid, role: r.yon == .giden ? .gonderen : .alici, keyMaterial: km, files: r.dosyalar,
            sources: r.kaynaklar, destination: kok, completed: completed[aid] ?? [:],
            onEvent: { ev in Task { @MainActor in AktarModel.shared.engineEvent(aid: aid, token: token, ev) } })
        if r.yedek {
            job.hedefKlasor = { YedekYol.klasor(kok: kok, degisme: $0.degisme) }
            job.atlanan = r.atlanan
        }
        return job
    }

    /// Ayni cihaz mi: ayni adres ailesinde adresler esit olmali. Bilinmiyorsa ya da aile farkliysa
    /// karsilastirilamaz; sifreleme (oturum anahtari) zaten yetkisiz baglantiyi reddeder.
    /// 47823 ilk kapisi: Aktar acik, aktif oturum var ve adres oturumdaki bir telefonla ayni (aktarim ve kamera).
    func veriBaglantisiKabul(host: String?) -> Bool {
        guard enabled else { return false }
        return EsYonetici.shared.bagliEsler.contains { $0.aktarKeyMaterial != nil && Self.sameDevice(host, $0.aktarPeerHost) }
    }

    private static func sameDevice(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return true }
        if a.contains(":") != b.contains(":") { return true }
        return a == b
    }

    // MARK: Motor olaylari

    private func engineEvent(aid: String, token: UUID, _ ev: AktarEngineEvent) {
        guard tokens[aid] == token, let i = index(aid) else { return }
        switch ev {
        case .progress(let bytes):
            let now = Date()
            if let last = lastProgress[aid] {
                let dt = now.timeIntervalSince(last.at)
                if dt > 0.05 {
                    let inst = Double(max(0, bytes - last.bytes)) / dt
                    records[i].hiz = records[i].hiz == 0 ? inst : records[i].hiz * 0.6 + inst * 0.4
                    lastProgress[aid] = (bytes, now)
                }
            } else {
                lastProgress[aid] = (bytes, now)
            }
            records[i].bayt = bytes
            if records[i].durum != .suruyor, records[i].durum.etkin { records[i].durum = .suruyor }
        case .fileDone(let fid, let url):
            completed[aid, default: [:]][fid] = url
            records[i].konumlar.append(url)
        case .allDone(let failed):
            guard records[i].yon == .gelen else { return }
            yolla(.aktarBitti(AktarBitti(aid: aid, sonuc: failed.isEmpty ? .tamam : .hata,
                                         hatali: failed.isEmpty ? nil : failed)), es: records[i].es)
            records[i].hiz = 0
            if failed.isEmpty {
                records[i].bayt = records[i].toplam
                records[i].durum = .bitti
                if records[i].yedek { YedekModel.shared.alindi() }
                else { TaraModel.shared.alindi(records[i].konumlar, es: records[i].es); AlertCenter.shared.aktarInfo(title: String(localized: "Aktar: alındı"), body: String(localized: "\(records[i].baslik) · \(Self.folder.lastPathComponent) klasörüne kaydedildi")) }
            } else {
                records[i].durum = .hata(String(localized: "\(failed.count) dosya doğrulanamadı"))
            }
            finishConnection(aid, close: false)   // kapatmayi gonderen yapar (motor 10 sn sonra yine kapatir)
        case .closed(let c):
            conns[aid] = nil; tokens[aid] = nil
            guard records[i].durum.etkin else { return }
            records[i].hiz = 0
            switch c {
            case .normal, .dropped:
                records[i].durum = .kesildi
                scheduleExpiry(aid, after: Self.resumeWindow) { $0.expireResume(aid) }
            case .failed(let msg):
                abort(aid, notifyPeer: true, reason: msg)
            }
        }
    }

    // MARK: Karsidan gelen kontrol mesajlari

    func offerReceived(_ t: AktarTeklif, es: Data) {
        guard index(t.aid) == nil else { return }
        let peer = Self.ad(es)
        func refuse(_ n: AktarNeden) { yolla(.aktarYanit(AktarYanit(aid: t.aid, kabul: false, neden: n)), es: es) }
        guard t.gecerli else { refuse(.reddedildi); return }
        guard enabled else { refuse(.kapali); return }
        if t.oto == AktarTeklif.otoYedek { yedekOffer(t, peer: peer, es: es); return }
        guard Self.hasSpace(t.gercekToplam, in: Self.folder) else { refuse(.yerYok); return }
        records.insert(AktarKayit(id: t.aid, es: es, yon: .gelen, cihaz: peer, dosyalar: t.dosyalar, toplam: t.gercekToplam,
                                  durum: .onayBekliyor), at: 0)
        trim()
        let istek = t.oto == AktarTeklif.otoIstek
            && (DosyaModel.shared.istekBeklenen(es: es) || TaraModel.shared.teklifBekleniyor(t, es: es) || KameraModel.shared.fotoBekleniyor(t, es: es))
        if Self.autoAyar.kabulEt(.telefon, istek: istek, ekranOto: t.otoEkranKabul && Gunluk.ekranOto) {
            respond(t.aid, accept: true)
        } else {
            AlertCenter.shared.aktarOffer(aid: t.aid, body: String(localized: "\(peer) \(Self.describe(t.dosyalar)) göndermek istiyor"))
            scheduleExpiry(t.aid, after: Self.offerTimeout) { $0.expireOffer(t.aid) }
        }
    }

    /// Foto yedegi teklifi (bolum 19.2): ayar kapaliysa `kapali`; ayni ad + boyut varsa atlanir; sormadan kabul.
    private func yedekOffer(_ t: AktarTeklif, peer: String, es: Data) {
        func refuse(_ n: AktarNeden) { yolla(.aktarYanit(AktarYanit(aid: t.aid, kabul: false, neden: n)), es: es) }
        // Yedek yalniz birincil esten alinir.
        guard YedekAyar.kabul, es == EsYonetici.shared.birincil else { refuse(.kapali); return }
        guard t.otoYedekGecerli else { refuse(.reddedildi); return }
        let kok = YedekAyar.klasor
        let atla = YedekYol.atlananlar(teklif: t, kok: kok) { url in
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
        }
        if atla.count == t.dosyalar.count {
            // Hepsi zaten var: veri baglantisi acilmaz.
            yolla(.aktarYanit(AktarYanit(aid: t.aid, kabul: true, atla: atla)), es: es)
            return
        }
        let atlaSet = Set(atla)
        var r = AktarKayit(id: t.aid, es: es, yon: .gelen, cihaz: peer, dosyalar: t.dosyalar, toplam: t.gercekToplam, durum: .onayBekliyor)
        r.yedek = true; r.atlanan = atlaSet
        records.insert(r, at: 0)
        trim()
        respond(t.aid, accept: true)
    }

    func replyReceived(_ y: AktarYanit, es: Data) {
        guard let i = index(y.aid), EsYetki.ayniEs(records[i].es, es), records[i].yon == .giden, records[i].durum == .yanitBekleniyor else { return }
        if y.kabul {
            records[i].durum = .baglaniyor
            scheduleExpiry(y.aid, after: Self.offerTimeout) { $0.expireResume(y.aid) }
        } else {
            expiry[y.aid]?.cancel(); expiry[y.aid] = nil
            let why: String = switch y.neden {
            case .yerYok: String(localized: "Telefonda yer yok")
            case .kapali: String(localized: "Telefonda Aktar kapalı")
            default: String(localized: "Telefon reddetti")
            }
            records[i].durum = .hata(why)
        }
    }

    func cancelReceived(_ c: AktarIptal, es: Data) {
        guard let i = index(c.aid), EsYetki.ayniEs(records[i].es, es), records[i].durum.etkin else { return }
        if records[i].durum == .onayBekliyor {
            AlertCenter.shared.aktarRemoveOffer(aid: c.aid)
            expiry[c.aid]?.cancel(); expiry[c.aid] = nil
            records.remove(at: i)
        } else {
            abort(c.aid, notifyPeer: false, reason: String(localized: "Telefon iptal etti"))
        }
    }

    func doneReceived(_ b: AktarBitti, es: Data) {
        guard let i = index(b.aid), EsYetki.ayniEs(records[i].es, es), records[i].yon == .giden, records[i].durum.etkin else { return }
        records[i].hiz = 0
        if b.sonuc == .tamam {
            records[i].bayt = records[i].toplam
            records[i].durum = .bitti
        } else {
            records[i].durum = .hata(String(localized: "\(b.hatali?.count ?? 1) dosya aktarılamadı"))
        }
        finishConnection(b.aid)
    }

    /// Kontrol oturumu bitti: yanit / baglanti bekleyen kayitlar iptal; suren veri baglantilari kendi akisini bitirir.
    func sessionEnded(es: Data) {
        for r in records where r.durum.etkin && EsYetki.ayniEs(r.es, es) {
            switch r.durum {
            case .onayBekliyor:
                AlertCenter.shared.aktarRemoveOffer(aid: r.id)
                expiry[r.id]?.cancel(); expiry[r.id] = nil
                records.removeAll { $0.id == r.id }
            case .yanitBekleniyor, .baglaniyor, .kesildi:
                abort(r.id, notifyPeer: false, reason: String(localized: "Telefon bağlantısı koptu"))
            default: break
            }
        }
    }

    // MARK: Kullanici eylemleri

    /// Gelen teklifi kabul et / reddet (bildirim eylemi ya da panel dugmesi).
    func respond(_ aid: String, accept: Bool) {
        guard let i = index(aid), records[i].yon == .gelen, records[i].durum == .onayBekliyor else { return }
        if records[i].localSend { LocalSendModel.shared.respond(aid, accept: accept); return }
        if records[i].quickShare { QuickShareModel.shared.respond(aid, accept: accept); return }
        expiry[aid]?.cancel(); expiry[aid] = nil
        AlertCenter.shared.aktarRemoveOffer(aid: aid)
        let es = records[i].es
        guard accept else {
            yolla(.aktarYanit(AktarYanit(aid: aid, kabul: false, neden: .reddedildi)), es: es)
            records.remove(at: i)
            return
        }
        guard enabled else {
            yolla(.aktarYanit(AktarYanit(aid: aid, kabul: false, neden: .kapali)), es: es)
            records.remove(at: i)
            return
        }
        let kok = Self.kok(yedek: records[i].yedek)
        let gerekli = records[i].toplam - records[i].dosyalar.filter { records[i].atlanan.contains($0.fid) }.reduce(Int64(0)) { $0 &+ max(0, $1.boyut) }
        guard Self.hasSpace(gerekli, in: kok) else {
            yolla(.aktarYanit(AktarYanit(aid: aid, kabul: false, neden: .yerYok)), es: es)
            records.remove(at: i)
            showNotice(String(localized: "Diskte yer yok"))
            return
        }
        try? FileManager.default.createDirectory(at: kok, withIntermediateDirectories: true)
        records[i].durum = .baglaniyor
        records[i].baslangic = Date()
        let atla = records[i].atlanan.sorted()
        // Dinleyici portu henuz hazir degilse kisa bekle; hazir olmazsa kabul gondermeden hata ver.
        let l = listener
        Task { [weak self] in
            let port = await AktarPort.bekle { l?.port }
            guard let self, let j = self.index(aid), self.records[j].durum == .baglaniyor else { return }
            guard let port else {
                self.yolla(.aktarYanit(AktarYanit(aid: aid, kabul: false, neden: .kapali)), es: es)
                self.records[j].durum = .hata(Self.notReady)
                return
            }
            self.yolla(.aktarYanit(AktarYanit(aid: aid, kabul: true,
                                                               port: AktarPort.ekPort(port, tercih: AktarListener.preferredPort),
                                                               atla: atla.isEmpty ? nil : atla)), es: es)
            self.scheduleExpiry(aid, after: Self.offerTimeout) { $0.expireResume(aid) }
        }
    }

    /// Kullanici aktarimi iptal eder.
    func cancel(_ aid: String) {
        guard let i = index(aid), records[i].durum.etkin else { return }
        if records[i].localSend { LocalSendModel.shared.cancel(aid); return }
        if records[i].quickShare { QuickShareModel.shared.cancel(aid); return }
        if records[i].durum == .onayBekliyor { respond(aid, accept: false); return }
        abort(aid, notifyPeer: true, reason: String(localized: "İptal edildi"))
    }

    func remove(_ aid: String) {
        guard let i = index(aid), !records[i].durum.etkin else { return }
        records.remove(at: i)
    }

    /// "Temizle": biten / basarisiz kayitlar (tarayici etkinligi dahil) silinir; aktif olanlara dokunulmaz.
    func clearFinished() {
        records = AktarListe.temizle(records) { $0.durum.etkin }
        BrowserModel.shared.clearFinished()
        showAll = false
    }

    /// Dosyalari gonder (surukle-birak ya da Dosya sec). Klasorler atlanir.
    /// `es`: hedef; nil ise secili es (arayuz eylemleri).
    func send(_ urls: [URL], oto: String? = nil, es hedefEs: Data? = nil) {
        guard enabled else { showNotice(String(localized: "Aktar kapalı. Ayarlar > Telefon bölümünden aç.")); return }
        guard let es = hedefEs ?? PhoneModel.shared.es, EsYonetici.shared.bagli(es) else { showNotice(String(localized: "Telefon bağlı değil")); return }
        var files: [AktarDosya] = []
        var sources: [Int: URL] = [:]
        var skipped = 0
        for url in urls {
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .contentTypeKey])
            guard v?.isDirectory != true, let size = v?.fileSize, files.count < AktarTeklif.enFazlaDosya else { skipped += 1; continue }
            let fid = files.count
            let mime = v?.contentType?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? AktarDosya.bilinmeyenTur
            files.append(AktarDosya(fid: fid, ad: url.lastPathComponent, boyut: Int64(size), tur: mime,
                                    degisme: v?.contentModificationDate.map { Int64($0.timeIntervalSince1970) }))
            sources[fid] = url
        }
        guard !files.isEmpty else { showNotice(String(localized: "Klasörler gönderilemez, dosya seç")); return }
        if skipped > 0 { showNotice(String(localized: "\(skipped) klasör atlandı")) }
        let aid = UUID().uuidString.lowercased()
        let total = files.reduce(Int64(0)) { $0 + $1.boyut }
        let peer = Self.ad(es)
        var r = AktarKayit(id: aid, es: es, yon: .giden, cihaz: peer, dosyalar: files, toplam: total, durum: .yanitBekleniyor)
        r.kaynaklar = sources
        r.konumlar = files.compactMap { sources[$0.fid] }
        records.insert(r, at: 0)
        trim()
        // Dinleyici portu hazir olana dek en cok 2 sn bekle; hazir degilse teklif gonderme.
        let l = listener
        Task { [weak self] in
            let port = await AktarPort.bekle { l?.port }
            guard let self, let j = self.index(aid), self.records[j].durum == .yanitBekleniyor else { return }
            guard let port else { self.records[j].durum = .hata(Self.notReady); return }
            self.yolla(.aktarTeklif(AktarTeklif(aid: aid, dosyalar: files, toplam: total,
                port: AktarPort.ekPort(port, tercih: AktarListener.preferredPort), oto: oto)), es: es)
            self.scheduleExpiry(aid, after: Self.offerTimeout) { $0.expireOffer(aid) }
        }
    }

    func pickFiles() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.prompt = String(localized: "Gönder")
        NSApp.activate(ignoringOtherApps: true)
        p.begin { resp in
            guard resp == .OK else { return }
            let urls = p.urls
            Task { @MainActor in AktarModel.shared.send(urls) }
        }
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.prompt = String(localized: "Seç")
        p.directoryURL = Self.folder.deletingLastPathComponent()
        p.begin { resp in
            guard resp == .OK, let u = p.url else { return }
            UserDefaults.standard.set(u.path, forKey: SettingsKey.aktarFolder)
        }
    }

    func reveal(_ r: AktarKayit) {
        let existing = r.konumlar.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.isEmpty { NSWorkspace.shared.open(Self.folder) }
        else { NSWorkspace.shared.activateFileViewerSelecting(existing) }
    }

    // MARK: Ic

    private func yolla(_ m: PeerMessage, es: Data?) { EsYonetici.shared.gonder(m, es: es) }

    private static func ad(_ es: Data) -> String {
        let p = EsYonetici.shared.oturum(es)
        return p?.phoneName ?? p?.paired?.name ?? String(localized: "Telefon")
    }

    private func index(_ aid: String) -> Int? { records.firstIndex { $0.id == aid } }

    private func finishConnection(_ aid: String, close: Bool = true) {
        expiry[aid]?.cancel(); expiry[aid] = nil
        completed[aid] = nil
        lastProgress[aid] = nil
        if close { conns[aid]?.finish() }
    }

    /// Aktarimi sonlandirir (hata / iptal): baglanti kapanir, yarim dosyalar silinir, istenirse karsiya `aktar.iptal` gider.
    private func abort(_ aid: String, notifyPeer: Bool, reason: String) {
        expiry[aid]?.cancel(); expiry[aid] = nil
        if let i = index(aid) {
            let r = records[i]
            records[i].durum = .hata(reason)
            records[i].hiz = 0
            if r.yon == .gelen { removeParts(r) }
        }
        if let c = conns[aid] { c.cancel(deleteParts: true) }
        conns[aid] = nil; tokens[aid] = nil
        completed[aid] = nil; lastProgress[aid] = nil
        if notifyPeer, let es = records.first(where: { $0.id == aid })?.es { yolla(.aktarIptal(AktarIptal(aid: aid)), es: es) }
    }

    private func removeParts(_ r: AktarKayit) {
        let fm = FileManager.default
        let done = completed[r.id] ?? [:]
        for f in r.dosyalar where done[f.fid] == nil {
            try? fm.removeItem(at: Self.kok(yedek: r.yedek).appendingPathComponent(AktarAd.partAdi(aid: r.id, fid: f.fid, ad: f.ad)))
        }
    }

    private func scheduleExpiry(_ aid: String, after seconds: TimeInterval, _ action: @escaping @MainActor (AktarModel) -> Void) {
        expiry[aid]?.cancel()
        expiry[aid] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    /// Teklif suresi doldu: gelen teklif sessizce kalkar; giden icin karsiya iptal gider.
    private func expireOffer(_ aid: String) {
        guard let i = index(aid) else { return }
        switch records[i].durum {
        case .onayBekliyor:
            AlertCenter.shared.aktarRemoveOffer(aid: aid)
            yolla(.aktarYanit(AktarYanit(aid: aid, kabul: false, neden: .reddedildi)), es: records[i].es)
            records.remove(at: i)
        case .yanitBekleniyor:
            abort(aid, notifyPeer: true, reason: String(localized: "Yanıt gelmedi"))
        default: break
        }
    }

    /// Veri baglantisi gelmedi / koptu ve pencere doldu.
    private func expireResume(_ aid: String) {
        guard let i = index(aid), records[i].durum == .baglaniyor || records[i].durum == .kesildi else { return }
        abort(aid, notifyPeer: true, reason: String(localized: "Bağlantı kurulamadı"))
    }

    private func trim() {
        var finished = 0
        records.removeAll { r in
            guard !r.durum.etkin else { return false }
            finished += 1
            return finished > Self.maxRecords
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

    static let notReady = String(localized: "Hazır değil, tekrar dene")

    // MARK: LocalSend kayitlari (LocalSendModel kullanir)

    func externalInsert(_ r: AktarKayit) {
        records.insert(r, at: 0)
        trim()
    }

    func externalUpdate(_ id: String, _ change: (inout AktarKayit) -> Void) {
        guard let i = index(id) else { return }
        change(&records[i])
    }

    func externalRemove(_ id: String) { records.removeAll { $0.id == id } }
    func externalRecord(_ id: String) -> AktarKayit? { index(id).map { records[$0] } }
    func externalNotice(_ text: String) { showNotice(text) }

    // MARK: Yardimcilar

    /// "3 fotoğraf", "2 video", "4 dosya" ya da tek dosyanin adi.
    static func describe(_ files: [AktarDosya]) -> String {
        if files.count == 1 { return files[0].ad }
        if files.allSatisfy({ $0.tur.hasPrefix("image/") }) { return String(localized: "\(files.count) fotoğraf") }
        if files.allSatisfy({ $0.tur.hasPrefix("video/") }) { return "\(files.count) video" }
        return String(localized: "\(files.count) dosya")
    }

    /// Klasor (yoksa en yakin ust klasor) diskinde `needed` bayt yer var mi; okunamazsa engel yok.
    nonisolated static func hasSpace(_ needed: Int64, in folder: URL) -> Bool {
        var url = folder
        let fm = FileManager.default
        while !fm.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        return AktarYer.yeterli(gereken: needed, bos: free)
    }
}
