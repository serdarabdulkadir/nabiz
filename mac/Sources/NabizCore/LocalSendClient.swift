// LocalSend istemcisi: prepare-upload, en cok 3 paralel HAM govdeli upload (URLSession uploadTask(fromFile:) akisla), cancel, register.
// https hedefte kendinden imzali sertifika: yaprak sertifikanin DER SHA-256'si duyurulan fingerprint ile esit olmali.
// Tum istekler (register ve cancel dahil) `LsHTTP.session(for:)` ile hedefin protokolunu ve pinlemeyi kullanir.
// Protokol: docs/protokol.md bolum 15.
import Foundation
import Security
import os

/// Sunucu sertifikasini sabitler (https hedefte). Eslesmezse baglanti kesilir. Yonlendirme izlenmez
/// (yonlendirme istegi sifresiz ya da baska bir adrese tasiyabilir).
public final class LsPinDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let expected: String
    public init(expectedFingerprint: String) { expected = expectedFingerprint }

    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              LsFingerprint.matches(expected: expected, der: SecCertificateCopyData(leaf) as Data) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Dosya basina gonderme ilerlemesi.
private final class LsProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onDelta: @Sendable (Int64) -> Void
    private let last = OSAllocatedUnfairLock<Int64>(initialState: 0)
    init(onDelta: @escaping @Sendable (Int64) -> Void) { self.onDelta = onDelta }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let d = last.withLock { l -> Int64 in let d = totalBytesSent - l; l = totalBytesSent; return d }
        if d > 0 { onDelta(d) }
    }
}

public enum LsSendResult: Equatable, Sendable {
    case done, rejected, busy, pinRequired, cancelled
    case failed(String)
}

public struct LsSendItem: Sendable {
    public let fid: Int
    public let url: URL
    public let ad: String
    public let boyut: Int64
    public let tur: String
    public let degisme: Int64?
    public init(fid: Int, url: URL, ad: String, boyut: Int64, tur: String, degisme: Int64?) {
        self.fid = fid; self.url = url; self.ad = ad; self.boyut = boyut; self.tur = tur; self.degisme = degisme
    }
}

public enum LsHTTP {
    public static func baseURL(_ d: LsDevice, _ path: String, query: [URLQueryItem] = []) -> URL? {
        var c = URLComponents()
        c.scheme = d.info.protocol
        c.host = d.ip.contains(":") ? "[\(d.ip)]" : d.ip
        c.port = d.info.port
        c.path = LsConst.api + "/" + path
        if !query.isEmpty { c.queryItems = query }
        // `host` koseli IPv6'yi kabul etmezse yedek: elle kur.
        if let u = c.url { return u }
        let host = d.ip.contains(":") ? "[\(d.ip)]" : d.ip
        var s = "\(d.info.protocol)://\(host):\(d.info.port)\(LsConst.api)/\(path)"
        if !query.isEmpty { s += "?" + query.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&") }
        return URL(string: s)
    }

    public static func session(for d: LsDevice) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpMaximumConnectionsPerHost = 3
        cfg.timeoutIntervalForResource = 24 * 3600
        return URLSession(configuration: cfg, delegate: LsPinDelegate(expectedFingerprint: d.info.fingerprint),
                          delegateQueue: nil)
    }

    /// Duyuru alinca: karsi cihaza kendi bilgimizi bildir (200 = tamam).
    public static func register(to d: LsDevice, own: LsInfo) async -> Bool {
        guard let url = baseURL(d, "register") else { return false }
        let s = session(for: d)
        defer { s.finishTasksAndInvalidate() }
        var req = URLRequest(url: url, timeoutInterval: 3)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = LsJSON.encodeInfo(own)
        guard let (_, resp) = try? await s.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}

/// Bir LocalSend gonderimi. `run()` iptal edilebilir (Task iptali ya da `cancel()`).
public final class LsSendJob: @unchecked Sendable {
    private let own: LsInfo
    private let device: LsDevice
    private let items: [LsSendItem]
    private let maxParallel: Int
    private let onAccepted: @Sendable () -> Void
    private let onProgress: @Sendable (Int64) -> Void
    private let session: URLSession
    private let sent = OSAllocatedUnfairLock<Int64>(initialState: 0)
    private let state = OSAllocatedUnfairLock<(cancelled: Bool, sessionId: String?)>(initialState: (false, nil))

    public init(own: LsInfo, device: LsDevice, items: [LsSendItem], maxParallel: Int = 3,
                onAccepted: @escaping @Sendable () -> Void, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.own = own; self.device = device; self.items = items; self.maxParallel = maxParallel
        self.onAccepted = onAccepted; self.onProgress = onProgress
        session = LsHTTP.session(for: device)
    }

    private var cancelled: Bool { state.withLock { $0.cancelled } }

    public func cancel() {
        state.withLock { $0.cancelled = true }
        session.invalidateAndCancel()
        Task { await postCancel() }
    }

    public func run() async -> LsSendResult {
        defer { session.finishTasksAndInvalidate() }
        let prep: LsPrepareResponse
        switch await prepare() {
        case .ok(let r): prep = r
        case .result(let r): return cancelled ? .cancelled : r
        }
        state.withLock { $0.sessionId = prep.sessionId }
        onAccepted()
        let todo = items.filter { prep.tokens[String($0.fid)] != nil }
        var failures = 0
        await withTaskGroup(of: Bool.self) { group in
            var it = todo.makeIterator()
            for _ in 0..<min(maxParallel, todo.count) {
                if let item = it.next() { group.addTask { await self.upload(item, prep) } }
            }
            for await ok in group {
                if !ok { failures += 1 }
                if !self.cancelled, let item = it.next() { group.addTask { await self.upload(item, prep) } }
            }
        }
        if cancelled { return .cancelled }
        if failures > 0 { await postCancel(); return .failed(String(localized: "\(failures) dosya gönderilemedi")) }
        return .done
    }

    private enum Prep { case ok(LsPrepareResponse), result(LsSendResult) }

    private static let identityFailed = String(localized: "Cihaz kimliği doğrulanamadı")

    private func prepare() async -> Prep {
        guard let url = LsHTTP.baseURL(device, "prepare-upload") else { return .result(.failed(String(localized: "Adres geçersiz"))) }
        let files = items.map {
            LsFile(id: String($0.fid), fileName: $0.ad, size: $0.boyut, fileType: $0.tur, modifiedSec: $0.degisme)
        }
        var req = URLRequest(url: url, timeoutInterval: 130)   // alici kullaniciya soruyor
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = LsJSON.encodePrepareRequest(info: own, files: files)
        do {
            let (data, resp) = try await session.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                guard let r = try? LsJSON.decodePrepareResponse(data) else { return .result(.failed(String(localized: "Yanıt anlaşılamadı"))) }
                return .ok(r)
            case 204: return .result(.done)
            case 401: return .result(.pinRequired)
            case 403: return .result(.rejected)
            case 409: return .result(.busy)
            case let c: return .result(.failed(String(localized: "Hata (\(c))")))
            }
        } catch let e as URLError where e.code == .cancelled {
            // Pin uyusmazligi da `.cancelled` doner; kullanici iptali degilse kimlik hatasidir.
            let byUser = cancelled || Task.isCancelled || device.info.protocol != "https"
            return .result(byUser ? .cancelled : .failed(Self.identityFailed))
        } catch let e as URLError where [.serverCertificateUntrusted, .secureConnectionFailed].contains(e.code) {
            return .result(.failed(Self.identityFailed))
        } catch {
            return .result(.failed(String(localized: "Bağlanılamadı")))
        }
    }

    private func upload(_ item: LsSendItem, _ prep: LsPrepareResponse) async -> Bool {
        guard !cancelled, let token = prep.tokens[String(item.fid)],
              let url = LsHTTP.baseURL(device, "upload", query: [
                URLQueryItem(name: "sessionId", value: prep.sessionId),
                URLQueryItem(name: "fileId", value: String(item.fid)),
                URLQueryItem(name: "token", value: token)]) else { return false }
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue(item.tur, forHTTPHeaderField: "Content-Type")
        let delegate = LsProgressDelegate { [self] d in onProgress(sent.withLock { $0 += d; return $0 }) }
        do {
            let (_, resp) = try await session.upload(for: req, fromFile: item.url, delegate: delegate)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch { return false }
    }

    private func postCancel() async {
        guard let sid = state.withLock({ $0.sessionId }),
              let url = LsHTTP.baseURL(device, "cancel", query: [URLQueryItem(name: "sessionId", value: sid)]) else { return }
        let s = LsHTTP.session(for: device)   // asil oturum iptal edilmis olabilir
        defer { s.finishTasksAndInvalidate() }
        var req = URLRequest(url: url, timeoutInterval: 3)
        req.httpMethod = "POST"
        _ = try? await s.data(for: req)
    }
}
