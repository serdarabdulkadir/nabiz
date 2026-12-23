import Foundation

// LocalSend alici cekirdegi (HTTP'den bagimsiz): prepare-upload / upload / cancel / info / register.
// Tek oturum (409); gorulen her teklif kullaniciya sorulur (otomatik kabul yok). Govde AKISLA AktarDosyaYazici'ya yazilir.
// Tek seri kuyruktan kullanilmalidir (kendi kilidi yok). Ayrinti: docs/protokol.md bolum 15, Android `LsReceiverCore.kt`.

public struct LsReply: Sendable, Equatable {
    public var status: Int
    public var body: Data
    public init(_ status: Int, body: Data = Data()) { self.status = status; self.body = body }
    public static func json(_ status: Int, _ data: Data) -> LsReply { LsReply(status, body: data) }
    public static func error(_ status: Int, _ message: String) -> LsReply { LsReply(status, body: LsJSON.encodeError(message)) }
    public var contentType: String { body.isEmpty ? "application/octet-stream" : "application/json" }
}

public enum LsEnd: Equatable, Sendable { case done, failed, cancelled }

public protocol LsReceiveEvents: AnyObject, Sendable {
    /// Kullaniciya sorulacak teklif; cevap `decide(sessionId:accept:)` ile gelir.
    func ask(sessionId: String, sender: LsInfo, ip: String, files: [AktarDosya])
    func progress(sessionId: String, bytes: Int64)
    func fileDone(sessionId: String, fid: Int, url: URL)
    /// Oturum bitti (teklif bekleyen ya da acik oturum). `detail`: kisa hata / iptal nedeni.
    func finished(sessionId: String, end: LsEnd, detail: String?)
}

public enum LsUploadStart {
    case sink(LsUploadSink)
    case reply(LsReply)
}

/// IP basina kayan pencere hiz siniri (prepare-upload: dakikada 6). Saf; saat disaridan verilir.
public struct LsHizSiniri: Sendable {
    public let limit: Int
    public let pencere: TimeInterval
    private var kayit: [String: [Date]] = [:]

    public init(limit: Int = 6, pencere: TimeInterval = 60) { self.limit = limit; self.pencere = pencere }

    /// Istek kabul edilebilir mi; kabulse sayilir.
    public mutating func izinVer(_ ip: String, simdi: Date) -> Bool {
        var l = (kayit[ip] ?? []).filter { simdi.timeIntervalSince($0) < pencere }
        guard l.count < limit else { kayit[ip] = l; return false }
        l.append(simdi)
        kayit[ip] = l
        if kayit.count > 256 { kayit = kayit.filter { ($0.value.last.map { simdi.timeIntervalSince($0) < pencere }) ?? false } }
        return true
    }
}

public final class LsReceiverCore: @unchecked Sendable {
    public static let maxFiles = AktarTeklif.enFazlaDosya
    public static let maxJSONBody = 8 * 1024 * 1024
    /// IP basina prepare-upload siniri: dakikada 6; asilirsa 429.
    private var prepareSiniri = LsHizSiniri(limit: 6, pencere: 60)

    final class Session {
        let id: String
        let ip: String
        let files: [String: LsFile]
        let fids: [String: Int]
        let sender: LsInfo
        var tokens: [String: String] = [:]
        var open = false
        var cancelled = false
        var lastActivity: Date
        var writers: [String: AktarDosyaYazici] = [:]
        var written: [String: Int64] = [:]
        var done: [String: URL] = [:]
        var active: Set<String> = []
        var pendingReply: ((LsReply) -> Void)?
        var lastProgress = Date.distantPast
        init(id: String, ip: String, files: [String: LsFile], fids: [String: Int], sender: LsInfo, now: Date) {
            self.id = id; self.ip = ip; self.files = files; self.fids = fids; self.sender = sender; lastActivity = now
        }
        var doneBytes: Int64 { done.keys.reduce(0) { $0 + (files[$1]?.size ?? 0) } + written.values.reduce(0, +) }
    }

    private let selfInfo: () -> LsInfo
    private let destination: () -> URL
    private let hasSpace: (Int64, URL) -> Bool
    private let events: LsReceiveEvents
    private let onRegister: (LsInfo, String) -> Void
    let now: () -> Date
    private let idle: TimeInterval
    private(set) var session: Session?

    public init(selfInfo: @escaping () -> LsInfo, destination: @escaping () -> URL,
                hasSpace: @escaping (Int64, URL) -> Bool = { _, _ in true},
                events: LsReceiveEvents, onRegister: @escaping (LsInfo, String) -> Void = { _, _ in },
                now: @escaping () -> Date = Date.init, idle: TimeInterval = 300) {
        self.selfInfo = selfInfo; self.destination = destination; self.hasSpace = hasSpace; self.events = events
        self.onRegister = onRegister; self.now = now; self.idle = idle
    }

    public var hasSession: Bool { session != nil }
    public var sessionID: String? { session?.id }

    // MARK: JSON uclari (upload haric)

    /// `reply` tam bir kez cagrilir (prepare-upload kullanici karari beklerse sonradan).
    public func handle(method: String, path: String, query: [String: String], body: Data, ip: String,
                       reply: @escaping (LsReply) -> Void) {
        switch (method, path) {
        case ("GET", LsConst.api + "/info"):
            reply(.json(200, LsJSON.encodeInfo(selfInfo())))
        case ("POST", LsConst.api + "/register"):
            guard let (info, _) = try? LsJSON.decodeInfoText(body) else { reply(.error(400, "Geçersiz istek")); return }
            onRegister(info, ip)
            reply(.json(200, LsJSON.encodeInfo(selfInfo())))
        case ("POST", LsConst.api + "/prepare-upload"):
            prepare(body: body, ip: ip, reply: reply)
        case ("POST", LsConst.api + "/cancel"):
            reply(cancel(query: query, ip: ip))
        default:
            reply(.error(404, "Bulunamadı"))
        }
    }

    // MARK: prepare-upload

    private func prepare(body: Data, ip: String, reply: @escaping (LsReply) -> Void) {
        guard prepareSiniri.izinVer(ip, simdi: now()) else { reply(.error(429, "Çok sık istek")); return }
        guard let req = try? LsJSON.decodePrepareRequest(body), req.files.count <= Self.maxFiles else {
            reply(.error(400, "Geçersiz istek")); return
        }
        if req.files.isEmpty { reply(LsReply(204)); return }
        if let cur = session {
            if !cur.active.isEmpty || now().timeIntervalSince(cur.lastActivity) < idle {
                reply(.error(409, "Başka bir aktarım sürüyor")); return
            }
            end(cur, .failed, String(localized: "Yarıda kaldı"))
        }
        // Toplam tasma denetimiyle toplanir; negatif boyut ya da tasma reddedilir.
        var total: Int64 = 0
        for f in req.files {
            let (sum, tasti) = total.addingReportingOverflow(f.size)
            guard f.size >= 0, !tasti else { reply(.error(400, "Geçersiz istek")); return }
            total = sum
        }
        guard hasSpace(total, destination()) else { reply(.error(500, "Yeterli yer yok")); return }
        let ids = Set(req.files.map(\.id))
        guard ids.count == req.files.count else { reply(.error(400, "Geçersiz istek")); return }
        let sid = UUID().uuidString.lowercased()
        var fids: [String: Int] = [:]
        for (i, f) in req.files.enumerated() { fids[f.id] = i }
        let s = Session(id: sid, ip: ip, files: Dictionary(uniqueKeysWithValues: req.files.map { ($0.id, $0) }),
                        fids: fids, sender: req.info, now: now())
        s.pendingReply = reply
        session = s
        let list = req.files.enumerated().map {
            AktarDosya(fid: $0.offset, ad: $0.element.fileName, boyut: $0.element.size, tur: $0.element.fileType,
                       degisme: $0.element.modifiedSec)
        }
        events.ask(sessionId: sid, sender: req.info, ip: ip, files: list)
    }

    /// Kullanici karari. Kabulde 200 + token'lar; redde 403 ve oturum kalkar.
    public func decide(sessionId: String, accept: Bool) {
        guard let s = session, s.id == sessionId, !s.open, let reply = s.pendingReply else { return }
        s.pendingReply = nil
        guard accept else {
            reply(.error(403, "Reddedildi"))
            end(s, .cancelled, nil)
            return
        }
        s.tokens = Dictionary(uniqueKeysWithValues: s.files.keys.map { ($0, Self.token()) })
        s.open = true
        s.lastActivity = now()
        reply(.json(200, LsJSON.encodePrepareResponse(sessionId: s.id, tokens: s.tokens)))
    }

    static func token() -> String { AktarHex.string((0..<16).map { _ in UInt8.random(in: 0...255) }) }

    // MARK: upload

    /// Basliklar okununca: gecerliyse veriyi alacak `LsUploadSink`, degilse hazir yanit.
    public func beginUpload(query: [String: String], ip: String, contentLength: Int?) -> LsUploadStart {
        guard let sid = query["sessionId"], let fid = query["fileId"], let tok = query["token"],
              !sid.isEmpty, !fid.isEmpty, !tok.isEmpty else { return .reply(.error(400, "Eksik parametre")) }
        guard let s = session, s.id == sid, s.open, !s.cancelled, s.ip == ip, s.tokens[fid] == tok,
              let lf = s.files[fid], let index = s.fids[fid] else { return .reply(.error(403, "Geçersiz token")) }
        guard s.done[fid] == nil, !s.active.contains(fid) else { return .reply(.error(409, "Dosya zaten alınıyor")) }
        if let n = contentLength, Int64(n) != lf.size { return .reply(.error(400, "Boyut uyuşmuyor")) }
        let dest = destination()
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let part = dest.appendingPathComponent(AktarAd.partAdi(aid: s.id, fid: index, ad: lf.fileName))
        try? FileManager.default.removeItem(at: part)   // LocalSend'de devam yok: her yukleme bastan
        guard let w = try? AktarDosyaYazici(partURL: part, ad: lf.fileName, boyut: lf.size, degisme: lf.modifiedSec,
                                            fid: index, devamEt: 0) else { return .reply(.error(500, "Alınamadı")) }
        s.writers[fid] = w
        s.active.insert(fid)
        s.written[fid] = 0
        s.lastActivity = now()
        return .sink(LsUploadSink(core: self, session: s, fileId: fid, file: lf, writer: w))
    }

    // MARK: cancel

    private func cancel(query: [String: String], ip: String) -> LsReply {
        guard let s = session else { return LsReply(200) }
        if let sid = query["sessionId"], !sid.isEmpty, sid != s.id { return LsReply(200) }
        guard s.ip == ip else { return .error(403, "Geçersiz istemci") }
        end(s, .cancelled, String(localized: "Gönderen iptal etti"))
        return LsReply(200)
    }

    /// Kullanici (alici) vazgecti; gonderene ayrica bildirim yoktur (baglanti kesilir).
    public func cancelByUser(sessionId: String) {
        guard let s = session, s.id == sessionId else { return }
        if !s.open, let r = s.pendingReply { s.pendingReply = nil; r(.error(403, "Reddedildi")) }
        end(s, .cancelled, nil)
    }

    /// Teklif beklerken gonderen baglantiyi kapatti.
    public func connectionLost(sessionId: String) {
        guard let s = session, s.id == sessionId, !s.open else { return }
        s.pendingReply = nil
        end(s, .cancelled, String(localized: "Gönderen vazgeçti"))
    }

    /// Duran (hareketsiz) acik oturumu temizler.
    public func reap() {
        guard let s = session, s.open, s.active.isEmpty, now().timeIntervalSince(s.lastActivity) > idle else { return }
        end(s, .failed, String(localized: "Yarıda kaldı"))
    }

    public func shutdown() {
        guard let s = session else { return }
        if !s.open, let r = s.pendingReply { s.pendingReply = nil; r(.error(403, "Reddedildi")) }
        end(s, .cancelled, String(localized: "Durduruldu"))
    }

    // MARK: Ic

    func end(_ s: Session, _ end: LsEnd, _ detail: String?) {
        guard session === s else { return }
        session = nil
        s.cancelled = true
        if end != .done {
            for (fid, w) in s.writers where s.done[fid] == nil { w.kapat(sil: true) }
        }
        events.finished(sessionId: s.id, end: end, detail: detail)
    }

    func emitProgress(_ s: Session, force: Bool = false) {
        let t = now()
        guard force || t.timeIntervalSince(s.lastProgress) >= 0.1 else { return }
        s.lastProgress = t
        events.progress(sessionId: s.id, bytes: s.doneBytes)
    }

    func fileFinished(_ s: Session, fileId: String, url: URL) {
        s.done[fileId] = url
        s.written[fileId] = nil
        s.writers[fileId] = nil
        s.lastActivity = now()
        events.fileDone(sessionId: s.id, fid: s.fids[fileId] ?? 0, url: url)
        emitProgress(s, force: true)
        if s.done.count == s.files.count { end(s, .done, nil) }
    }
}

/// Tek dosyanin govdesini alir (ham bayt, akisla). `write` her parcada, `finish` govde bitince, `abort` baglanti kopunca.
public final class LsUploadSink {
    private let core: LsReceiverCore
    private let session: LsReceiverCore.Session
    private let fileId: String
    private let file: LsFile
    private let writer: AktarDosyaYazici
    private var closed = false

    init(core: LsReceiverCore, session: LsReceiverCore.Session, fileId: String, file: LsFile, writer: AktarDosyaYazici) {
        self.core = core; self.session = session; self.fileId = fileId; self.file = file; self.writer = writer
    }

    /// Hata: baglanti kapatilmali; sink kendini temizler.
    public func write(_ data: Data) throws {
        guard !closed else { throw AktarYazmaHatasi.kapali }
        guard !session.cancelled else { release(deletePart: true); throw AktarYazmaHatasi.kapali }
        do { try writer.yaz(ofset: writer.yazilan, bayt: data) } catch { release(deletePart: true); throw error }
        session.written[fileId] = Int64(writer.yazilan)
        session.lastActivity = core.now()
        core.emitProgress(session)
    }

    /// Govde tamam: boyut ve (varsa) SHA-256 dogrulanir. 200 / 400 (boyut) / 422 (sha) / 500.
    public func finish() -> LsReply {
        guard !closed else { return .error(409, "İptal edildi") }
        closed = true
        session.active.remove(fileId)
        if session.cancelled { writer.kapat(sil: true); return .error(409, "İptal edildi") }
        let want = file.sha256 ?? writer.sha256
        do {
            switch try writer.bitir(sha256: want, hedefKlasor: writer.partURL.deletingLastPathComponent()) {
            case .tamam(let url):
                core.fileFinished(session, fileId: fileId, url: url)
                return LsReply(200)
            case .shaUyusmuyor:
                session.written[fileId] = nil; session.writers[fileId] = nil
                return .error(422, "SHA-256 uyuşmuyor")
            case .eksik:
                writer.kapat(sil: true)
                session.written[fileId] = nil; session.writers[fileId] = nil
                return .error(400, "Boyut uyuşmuyor")
            }
        } catch {
            writer.kapat(sil: true)
            session.written[fileId] = nil; session.writers[fileId] = nil
            return .error(500, "Alınamadı")
        }
    }

    /// Govde tamamlanmadan baglanti koptu / iptal: yarim dosya silinir.
    public func abort() { release(deletePart: true) }

    private func release(deletePart: Bool) {
        guard !closed else { return }
        closed = true
        session.active.remove(fileId)
        session.written[fileId] = nil
        session.writers[fileId] = nil
        writer.kapat(sil: deletePart)
    }
}
