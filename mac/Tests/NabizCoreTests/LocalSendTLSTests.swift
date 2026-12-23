import Testing
import Foundation
import Network
import Security
import CryptoKit
import os
@testable import NabizCore

// Sifreli LocalSend (docs/protokol.md bolum 15): sertifika / parmak izi, tek portta TLS + duz HTTP, "yalniz sifreli",
// kaynak IP eslemesi. Her sey gecici dizinde ve loopback'te; anahtarliga ve Application Support'a yazilmaz.

private func tempDir(_ tag: String) -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-\(tag)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private enum Shared {
    static let identity: LsIdentity? = try? LsIdentityStore.loadOrCreate(directory: tempDir("kimlik"))
}

private func mode(_ url: URL) throws -> Int {
    try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

private func opensslOutput(_ args: [String]) throws -> Data {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: LsIdentityStore.opensslPath)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    #expect(p.terminationStatus == 0)
    return out
}

// MARK: Sunucu duzenegi

private final class AutoRecorder: LsReceiveEvents, @unchecked Sendable {
    struct State {
        var asked: [(sid: String, ip: String)] = []
        var done: [URL] = []
        var ends: [LsEnd] = []
        var registered: [String] = []
        var autoAccept = true
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    weak var server: LsServer?

    func ask(sessionId: String, sender: LsInfo, ip: String, files: [AktarDosya]) {
        let auto = state.withLock { s -> Bool in s.asked.append((sessionId, ip)); return s.autoAccept }
        guard auto, let server else { return }
        server.queue.async { server.core?.decide(sessionId: sessionId, accept: true) }
    }
    func progress(sessionId: String, bytes: Int64) {}
    func fileDone(sessionId: String, fid: Int, url: URL) { state.withLock { $0.done.append(url) } }
    func finished(sessionId: String, end: LsEnd, detail: String?) { state.withLock { $0.ends.append(end) } }

    var asked: [(sid: String, ip: String)] { state.withLock { $0.asked } }
    var done: [URL] { state.withLock { $0.done } }
    var registered: [String] { state.withLock { $0.registered } }
}

private final class Fixture: @unchecked Sendable {
    let inbox = tempDir("gelen")
    let outbox = tempDir("giden")
    let rec = AutoRecorder()
    let encryptedOnly = OSAllocatedUnfairLock(initialState: false)
    let identity: LsIdentity?
    let server: LsServer
    private(set) var port: UInt16 = 0

    private init(identity: LsIdentity?, timeouts: LsServer.Timeouts) {
        self.identity = identity
        let flag = encryptedOnly
        server = LsServer(port: 0, timeouts: timeouts, requiresEncryption: { flag.withLock { $0 } })
        rec.server = server
    }

    var core: LsReceiverCore {
        let info = LsInfo(alias: "Alici", fingerprint: identity?.fingerprint ?? "yedek",
                          protocol: identity == nil ? "http" : "https")
        return LsReceiverCore(selfInfo: { info }, destination: { [inbox] in inbox }, events: rec,
                              onRegister: { [rec] _, ip in rec.state.withLock { $0.registered.append(ip) } })
    }

    static func make(secure: Bool = true, timeouts: LsServer.Timeouts = .init()) async throws -> Fixture {
        var identity: LsIdentity?
        if secure {
            let required: LsIdentity = try #require(Shared.identity)
            identity = required
        }
        let f = Fixture(identity: identity, timeouts: timeouts)
        let core = f.core
        let port = await withCheckedContinuation { c in
            f.server.start(core: core, identity: identity) { c.resume(returning: $0) }
        }
        f.port = try #require(port)
        return f
    }

    deinit { server.stop() }

    func device(_ proto: String = "https", ip: String = "127.0.0.1", fingerprint: String? = nil) -> LsDevice {
        LsDevice(info: LsInfo(alias: "Alici", fingerprint: fingerprint ?? identity?.fingerprint ?? "yedek",
                              port: Int(port), protocol: proto), ip: ip, lastSeen: Date())
    }

    /// Rastgele icerikli dosya(lar) uretip gercek istemciyle gonderir.
    func send(to device: LsDevice, sizes: [Int] = [1000]) async throws -> (LsSendResult, [String: Data]) {
        var items: [LsSendItem] = []
        var contents: [String: Data] = [:]
        for (i, n) in sizes.enumerated() {
            var data = Data(count: n)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, n) }
            let name = "\(UUID().uuidString).bin"
            let url = outbox.appendingPathComponent(name)
            try data.write(to: url)
            contents[name] = data
            items.append(LsSendItem(fid: i, url: url, ad: name, boyut: Int64(n), tur: "application/octet-stream", degisme: nil))
        }
        let own = LsInfo(alias: "Gonderen", fingerprint: "GFP", protocol: "https")
        let job = LsSendJob(own: own, device: device, items: items, onAccepted: {}, onProgress: { _ in })
        return (await job.run(), contents)
    }

    var inboxNames: [String] { (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? [] }
    var routeCount: Int { server.queue.sync { server.routes.count } }
    var hasSession: Bool { server.queue.sync { server.core?.hasSession ?? false } }
}

private func status(_ method: String, _ device: LsDevice, _ path: String, query: [URLQueryItem] = [],
                    body: Data? = nil) async throws -> Int {
    let url = try #require(LsHTTP.baseURL(device, path, query: query))
    let s = LsHTTP.session(for: device)
    defer { s.finishTasksAndInvalidate() }
    var req = URLRequest(url: url, timeoutInterval: 10)
    req.httpMethod = method
    let resp: URLResponse
    if let body { resp = try await s.upload(for: req, from: body).1 } else { resp = try await s.data(for: req).1 }
    return (resp as? HTTPURLResponse)?.statusCode ?? 0
}

private func eventually(_ timeout: TimeInterval = 5, _ check: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if check() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return check()
}

/// Ham baglanti (sertifika dogrulamasi yok): hazir olunca `request` yollar, karsi taraf kapatana dek okur.
private final class RawClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nabiz.test.raw")
    private let conn: NWConnection
    private let received = OSAllocatedUnfairLock(initialState: Data())
    private let flags = OSAllocatedUnfairLock(initialState: (ready: false, ended: false))

    init(port: UInt16, tls: Bool, send request: Data = Data()) {
        let params: NWParameters
        if tls {
            let o = NWProtocolTLS.Options()
            sec_protocol_options_set_verify_block(o.securityProtocolOptions, { _, _, done in done(true) }, queue)
            params = NWParameters(tls: o)
        } else {
            params = .tcp
        }
        conn = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.flags.withLock { $0.ready = true }
                if !request.isEmpty { self.conn.send(content: request, completion: .contentProcessed { _ in }) }
                self.receive()
            case .failed, .cancelled, .waiting: self.flags.withLock { $0.ended = true }
            default: break
            }
        }
        conn.start(queue: queue)
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data { self.received.withLock { $0.append(data) } }
            if complete || error != nil { self.flags.withLock { $0.ended = true } } else { self.receive() }
        }
    }

    var ready: Bool { flags.withLock { $0.ready } }
    var ended: Bool { flags.withLock { $0.ended } }
    var text: String { String(decoding: received.withLock { $0 }, as: UTF8.self) }
    func cancel() { conn.cancel() }
}

private let infoRequest = Data("GET /api/localsend/v2/info HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n".utf8)

// MARK: Kimlik

@Suite("LocalSend: sertifika", .timeLimit(.minutes(1))) struct LocalSendIdentityTests {
    @Test func uretilirParmakIziEslesirVeSabitKalir() throws {
        let dir = tempDir("sertifika").appendingPathComponent("localsend", isDirectory: true)
        let first = try LsIdentityStore.loadOrCreate(directory: dir)
        #expect(first.fingerprint.count == 64)
        #expect(first.fingerprint.allSatisfy { "0123456789ABCDEF".contains($0) })

        let cert = dir.appendingPathComponent(LsIdentityStore.certName).path
        let der = try opensslOutput(["x509", "-in", cert, "-outform", "DER"])
        #expect(der == first.certificateDER)
        #expect(AktarHex.string(SHA256.hash(data: der)).uppercased() == first.fingerprint)
        let printed = String(decoding: try opensslOutput(["x509", "-in", cert, "-noout", "-fingerprint", "-sha256"]), as: UTF8.self)
        #expect(printed.replacingOccurrences(of: ":", with: "").uppercased().contains(first.fingerprint))
        let text = String(decoding: try opensslOutput(["x509", "-in", cert, "-noout", "-text"]), as: UTF8.self)
        #expect(text.contains("id-ecPublicKey"))
        #expect(text.contains("CN=Nabiz"))

        #expect(try mode(dir) == 0o700)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!names.contains { $0.hasSuffix(".yeni") })
        for n in names { #expect(try mode(dir.appendingPathComponent(n)) == 0o600, "\(n)") }

        let p12 = dir.appendingPathComponent(LsIdentityStore.p12Name)
        let before = try Data(contentsOf: p12)
        let second = try LsIdentityStore.loadOrCreate(directory: dir)
        #expect(second.fingerprint == first.fingerprint)
        #expect(try Data(contentsOf: p12) == before)
    }

    @Test func bozuksaYenidenUretilir() throws {
        let dir = tempDir("bozuk")
        let first = try LsIdentityStore.loadOrCreate(directory: dir)
        let p12 = dir.appendingPathComponent(LsIdentityStore.p12Name)
        try Data("bozuk".utf8).write(to: p12)
        let second = try LsIdentityStore.loadOrCreate(directory: dir)
        #expect(second.fingerprint != first.fingerprint)
        #expect(try mode(p12) == 0o600)
        try Data("yanlis-parola\n".utf8).write(to: dir.appendingPathComponent(LsIdentityStore.passName))
        #expect(try LsIdentityStore.loadOrCreate(directory: dir).fingerprint != second.fingerprint)
    }

    @Test func opensslYoksaNil() async {
        let id = await LsIdentityStore.loadOrCreateAsync(directory: tempDir("yok"), openssl: "/yok/openssl")
        #expect(id == nil)
    }

    @Test func parmakIziKarsilastirmaVeAltYazi() {
        #expect(LsFingerprint.same("ABCD", "abcd"))
        #expect(!LsFingerprint.same("ABCD", "abce"))
        var list = LsDeviceList(selfFingerprint: "AABB")
        #expect(list.seen(LsInfo(alias: "Ben", fingerprint: "aabb"), ip: "1.1.1.1", now: Date()) == false)
        #expect(list.snapshot.isEmpty)
        #expect(LsText.subtitle("https") == "LocalSend")
        #expect(LsText.subtitle("http") == "LocalSend · şifresiz")
    }
}

// MARK: Sunucu

@Suite("LocalSend: TLS sunucu", .timeLimit(.minutes(1))) struct LocalSendTLSServerTests {
    @Test func ilkBaytAyrimi() {
        #expect(LsSniff.isTLS(Data([0x16, 0x03, 0x01])))
        for m in ["GET /", "POST /", ""] { #expect(!LsSniff.isTLS(Data(m.utf8))) }
    }

    @Test func tlsUctanUcaBirkacMegabayt() async throws {
        let f = try await Fixture.make()
        let (result, sent) = try await f.send(to: f.device(), sizes: [6 * 1024 * 1024 + 17, 3 * 1024 * 1024, 0, 100])
        #expect(result == .done)
        #expect(f.rec.asked.map(\.ip) == ["127.0.0.1"])
        #expect(f.rec.done.count == 4)
        for (name, data) in sent {
            #expect(try Data(contentsOf: f.inbox.appendingPathComponent(name)) == data, "\(data.count)")
        }
        #expect(await LsHTTP.register(to: f.device(), own: LsInfo(alias: "G", fingerprint: "GFP", protocol: "https")))
        #expect(f.rec.registered == ["127.0.0.1"])
        // Kucuk harfli parmak izi de kabul edilir.
        #expect(try await status("GET", f.device(fingerprint: f.identity!.fingerprint.lowercased()), "info") == 200)
    }

    @Test func yanlisParmakIziReddedilir() async throws {
        let f = try await Fixture.make()
        let wrong = f.device(fingerprint: String(repeating: "0", count: 64))
        let own = LsInfo(alias: "G", fingerprint: "GFP", protocol: "https")
        let (r1, _) = try await f.send(to: wrong)
        #expect(r1 == .failed("Cihaz kimliği doğrulanamadı"))
        #expect(await LsHTTP.register(to: wrong, own: own) == false)
        #expect(f.rec.asked.isEmpty && f.rec.registered.isEmpty)
        // Dogru parmak izinden sonra da yanlis olan reddedilir (TLS oturum onbellegi pinlemeyi atlatmaz).
        #expect(await LsHTTP.register(to: f.device(), own: own))
        #expect(await LsHTTP.register(to: wrong, own: own) == false)
        #expect(f.rec.registered.count == 1)
    }

    @Test func ayniPorttaDuzHTTP() async throws {
        let f = try await Fixture.make()
        let (result, sent) = try await f.send(to: f.device("http"), sizes: [2 * 1024 * 1024])
        #expect(result == .done)
        let (name, data) = try #require(sent.first)
        #expect(try Data(contentsOf: f.inbox.appendingPathComponent(name)) == data)
        #expect(f.routeCount == 0)   // duz HTTP koprusuz
        #expect(try await status("GET", f.device(), "info") == 200)
    }

    @Test func yalnizSifreliDuzHTTPye403() async throws {
        let f = try await Fixture.make()
        let plain = f.device("http")
        f.encryptedOnly.withLock { $0 = true }
        let (r, _) = try await f.send(to: plain)
        #expect(r == .rejected)
        #expect(await LsHTTP.register(to: plain, own: LsInfo(alias: "G", fingerprint: "GFP")) == false)
        #expect(try await status("GET", plain, "info") == 403)
        #expect(try await status("POST", plain, "cancel") == 403)
        #expect(try await status("POST", plain, "upload", query: [URLQueryItem(name: "sessionId", value: "s"),
            URLQueryItem(name: "fileId", value: "0"), URLQueryItem(name: "token", value: "t")],
            body: Data(count: 1024 * 1024)) == 403)
        #expect(f.rec.asked.isEmpty && f.rec.registered.isEmpty && f.inboxNames.isEmpty)
        #expect(!f.hasSession)
        // Sifreli yol calisir; ayar yeniden baslatmadan etkili.
        #expect(try await f.send(to: f.device()).0 == .done)
        f.encryptedOnly.withLock { $0 = false }
        #expect(try await f.send(to: plain).0 == .done)
    }

    @Test func kararBeklerkenAyarAcilirsaTokenGonderilmez() async throws {
        let f = try await Fixture.make()
        f.rec.state.withLock { $0.autoAccept = false }
        async let result = f.send(to: f.device("http")).0
        #expect(await eventually { f.rec.asked.count == 1 })
        f.encryptedOnly.withLock { $0 = true }
        let sid = try #require(f.rec.asked.first?.sid)
        f.server.queue.async { [server = f.server] in server.core?.decide(sessionId: sid, accept: true) }
        #expect(try await result == .rejected)
        #expect(!f.hasSession)
        #expect(f.inboxNames.isEmpty)
    }

    @Test func tlsUzerindeBuyukGovdeliRetYanitiUlasir() async throws {
        let f = try await Fixture.make()
        let code = try await status("POST", f.device(), "upload", query: [URLQueryItem(name: "sessionId", value: "s"),
            URLQueryItem(name: "fileId", value: "0"), URLQueryItem(name: "token", value: "t")],
            body: Data(count: 4 * 1024 * 1024))
        #expect(code == 403)
        #expect(f.inboxNames.isEmpty)
    }

    @Test func gercekKaynakIPKorunur() async throws {
        let f = try await Fixture.make()
        // Ic TLS baglantisi 127.0.0.1'dir; ::1'den gelen istemci ::1 gorunmeli.
        for proto in ["https", "http"] {
            let (r, _) = try await f.send(to: f.device(proto, ip: "::1"), sizes: [4096])
            #expect(r == .done, "\(proto)")
        }
        #expect(await LsHTTP.register(to: f.device(ip: "::1"), own: LsInfo(alias: "G", fingerprint: "GFP")))
        #expect(f.rec.asked.map(\.ip) == ["::1", "::1"])
        #expect(f.rec.registered == ["::1"])
    }

    @Test func eslemeKapanincaTemizlenir() async throws {
        let f = try await Fixture.make()
        let c = RawClient(port: f.port, tls: true)
        #expect(await eventually { c.ready })
        #expect(f.routeCount == 1)
        #expect(f.server.queue.sync { f.server.routes.values.first?.host } == "127.0.0.1")
        c.cancel()
        #expect(await eventually { f.routeCount == 0 })
    }

    @Test func eslemesizIcBaglantiReddedilir() async throws {
        let f = try await Fixture.make()
        let inner = try #require(f.server.queue.sync { f.server.innerPort })
        let direct = RawClient(port: inner, tls: true, send: infoRequest)
        #expect(await eventually { direct.ended })
        #expect(direct.text.isEmpty)
        // Ayni istek dis porttan yanitlanir ve son baytlar kapanmadan once ulasir.
        let viaFront = RawClient(port: f.port, tls: true, send: infoRequest)
        #expect(await eventually { viaFront.ended })
        #expect(viaFront.text.hasPrefix("HTTP/1.1 200"))
        #expect(viaFront.text.hasSuffix("}"))
        viaFront.cancel()
        #expect(await eventually { f.routeCount == 0 })
    }

    @Test func baytGelmeyenBaglantiKapanir() async throws {
        let f = try await Fixture.make(timeouts: .init(firstByte: 0.3))
        let silent = RawClient(port: f.port, tls: false)
        #expect(await eventually { silent.ready })
        #expect(await eventually { silent.ended })
        #expect(silent.text.isEmpty)
    }

    @Test func sertifikasizYalnizDuzHTTP() async throws {
        let f = try await Fixture.make(secure: false)
        #expect(try await f.send(to: f.device("http")).0 == .done)
        let tls = RawClient(port: f.port, tls: true, send: infoRequest)
        #expect(await eventually { tls.ended })
        #expect(tls.text.isEmpty)
        f.encryptedOnly.withLock { $0 = true }
        #expect(try await status("GET", f.device("http"), "info") == 403)
    }

    @Test func portDoluysaNil() async throws {
        let f = try await Fixture.make()
        let second = LsServer(port: f.port)
        let core = f.core
        let identity = f.identity
        let port = await withCheckedContinuation { c in second.start(core: core, identity: identity) { c.resume(returning: $0) } }
        #expect(port == nil)
        second.stop()
    }
}

// MARK: Hiz olcumu (yalniz NABIZ_BENCH=1 ile; normal `swift test`te atlanir)

@Suite("LocalSend: hiz olcumu", .enabled(if: ProcessInfo.processInfo.environment["NABIZ_BENCH"] != nil),
       .timeLimit(.minutes(5)))
struct LocalSendHizTests {
    /// Loopback (varsayilan 200 MB, NABIZ_BENCH_MB): duz HTTP ve sifreli (TLS kopru LsBridge). MB/sn stdout'a yazilir.
    @Test func buyukDosya() async throws {
        let mb = Int(ProcessInfo.processInfo.environment["NABIZ_BENCH_MB"] ?? "") ?? 200
        for secure in [false, true] {
            let f = try await Fixture.make(secure: secure)
            let t0 = Date()
            let (result, _) = try await f.send(to: f.device(secure ? "https" : "http"), sizes: [mb * 1_000_000])
            let s = Date().timeIntervalSince(t0)
            #expect(result == .done)
            print("BENCH localsend \(secure ? "tls" : "http") \(mb) MB: \(String(format: "%.1f", Double(mb) / s)) MB/s")
        }
    }
}
