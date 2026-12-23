// LocalSend sunucusu: tek TCP portunda (53317) iki mod. Baglantinin ilk bayti 0x16 ise TLS, degilse duz HTTP.
// Network.framework TLS dinleyicisi bayt koklayamadigi icin onde duz TCP dinleyici durur; TLS baglantilari yalniz
// 127.0.0.1'e bagli, rastgele portlu ic TLS dinleyicisine aktarilir. Gercek kaynak IP "ic kaynak portu -> IP" eslemesiyle
// tasinir; eslemesi olmayan ic baglanti reddedilir.
// Elle HTTP/1.1 (BrowserHTTP ayristiricisi, chunked acik). Upload govdesi AKISLA diske yazilir; JSON govdeler en cok 8 MB.
// Tum isler tek seri kuyrukta. Protokol: docs/protokol.md bolum 15.
import Foundation
import Network
import Security

public enum LsSniff {
    /// TLS el sikisma kaydi 0x16 ile baslar; HTTP istek satiri harfle baslar.
    public static func isTLS(_ data: Data) -> Bool { data.first == 0x16 }
}

protocol LsClosable: AnyObject { func close() }

public final class LsServer: @unchecked Sendable {
    public static let maxConnections = 64

    public struct Timeouts: Sendable {
        /// Baglanti acildi ama hic bayt gelmedi.
        public var firstByte: TimeInterval
        /// TLS el sikismasi.
        public var handshake: TimeInterval
        /// Hareketsiz HTTP baglantisi.
        public var idle: TimeInterval
        public init(firstByte: TimeInterval = 10, handshake: TimeInterval = 20, idle: TimeInterval = 300) {
            self.firstByte = firstByte; self.handshake = handshake; self.idle = idle
        }
    }

    public let queue = DispatchQueue(label: "nabiz.localsend", qos: .userInitiated)
    public private(set) var core: LsReceiverCore?

    private let requestedPort: UInt16
    private let requiresEncryption: @Sendable () -> Bool
    private let timeouts: Timeouts

    // Asagidakiler yalniz `queue` uzerinde okunur / yazilir.
    private var front: NWListener?
    private var inner: NWListener?
    private(set) var innerPort: UInt16?
    private var nextID = 0
    /// Dis porttan gelenler: ilk bayt bekleyen, duz HTTP ya da TLS koprusu.
    private var outer: [Int: LsClosable] = [:]
    /// Ic TLS dinleyicisinde el sikismasi suren ve HTTP'ye gecmis baglantilar.
    private var handshaking: [Int: NWConnection] = [:]
    private var secure: [Int: LsHTTPConnection] = [:]
    /// Ic baglantinin kaynak portu -> gercek istemci.
    private(set) var routes: [UInt16: (owner: Int, host: String)] = [:]

    /// `port` 0: sistem secer (test). `requiresEncryption` her istekte okunur (ayar yeniden baslatmadan etkili).
    public init(port: UInt16 = UInt16(LsConst.port), timeouts: Timeouts = Timeouts(),
                requiresEncryption: @escaping @Sendable () -> Bool = { false }) {
        requestedPort = port; self.timeouts = timeouts; self.requiresEncryption = requiresEncryption
    }

    /// Dinlemeye baslar. `identity` nil: yalniz duz HTTP. Her iki dinleyici hazir olunca dis portla, port doluysa /
    /// hata olursa nil ile `completion` bir kez cagrilir.
    public func start(core: LsReceiverCore, identity: LsIdentity?, completion: @escaping @Sendable (UInt16?) -> Void) {
        queue.async {
            self.stopLocked()
            self.core = core
            let report = ReportOnce(completion)
            if let identity { self.listenSecure(identity, report) } else { self.listenFront(report) }
        }
    }

    public func stop() { queue.async { self.stopLocked() } }

    private func stopLocked() {
        front?.cancel(); front = nil
        inner?.cancel(); inner = nil
        innerPort = nil
        for c in Array(outer.values) { c.close() }
        for c in Array(secure.values) { c.close() }
        for c in handshaking.values { c.cancel() }
        outer = [:]; secure = [:]; handshaking = [:]; routes = [:]
        core?.shutdown()
        core = nil
    }

    private func failListen(_ report: ReportOnce) {
        front?.cancel(); front = nil
        inner?.cancel(); inner = nil
        innerPort = nil
        report.fire(nil)
    }

    private static func tcpOptions(noDelay: Bool) -> NWProtocolTCP.Options {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = noDelay
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        return tcp
    }

    // MARK: Ic TLS dinleyicisi (yalniz loopback)

    private func listenSecure(_ identity: LsIdentity, _ report: ReportOnce) {
        let tls = NWProtocolTLS.Options()
        guard let local = sec_identity_create(identity.identity) else { failListen(report); return }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let params = NWParameters(tls: tls, tcp: Self.tcpOptions(noDelay: true))
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let l = try? NWListener(using: params) else { failListen(report); return }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self, let l, l === self.inner else { return }
            switch state {
            case .ready:
                guard self.innerPort == nil, let p = l.port?.rawValue else { return }
                self.innerPort = p
                self.listenFront(report)
            case .failed: self.failListen(report)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.acceptSecure(c) }
        inner = l
        l.start(queue: queue)
    }

    private func acceptSecure(_ conn: NWConnection) {
        guard core != nil, handshaking.count + secure.count < Self.maxConnections else { conn.cancel(); return }
        nextID += 1
        let id = nextID
        handshaking[id] = conn
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let self, let conn, self.handshaking[id] === conn else { return }
            switch state {
            case .ready: self.secureReady(id, conn)
            case .failed, .cancelled, .waiting:
                self.handshaking[id] = nil
                conn.cancel()
            default: break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeouts.handshake) { [weak self] in
            self?.handshaking.removeValue(forKey: id)?.cancel()
        }
    }

    /// El sikisma tamam. Kopru, istemcinin ilk baytini ancak eslemeyi yazdiktan sonra ilettigi icin esleme burada hazirdir.
    private func secureReady(_ id: Int, _ conn: NWConnection) {
        handshaking[id] = nil
        guard let core, case .hostPort(_, let port) = conn.endpoint, let route = routes[port.rawValue] else {
            conn.cancel(); return
        }
        let c = makeHTTP(conn, core: core, host: route.host, secure: true)
        c.onClose = { [weak self] in self?.secure[id] = nil }
        secure[id] = c
        c.start(alreadyStarted: true)
    }

    // MARK: Dis dinleyici

    private func listenFront(_ report: ReportOnce) {
        let params = NWParameters(tls: nil, tcp: Self.tcpOptions(noDelay: false))
        let made: NWListener?
        if requestedPort == 0 {
            made = try? NWListener(using: params)
        } else {
            made = NWEndpoint.Port(rawValue: requestedPort).flatMap { try? NWListener(using: params, on: $0) }
        }
        guard let l = made else { failListen(report); return }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self, let l, l === self.front else { return }
            switch state {
            case .ready: report.fire(l.port?.rawValue)
            case .failed, .waiting(.posix(.EADDRINUSE)): self.failListen(report)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        front = l
        l.start(queue: queue)
    }

    private func accept(_ conn: NWConnection) {
        guard core != nil, outer.count < Self.maxConnections else { conn.cancel(); return }
        nextID += 1
        let id = nextID
        let sniffer = LsSniffingConnection(conn: conn, queue: queue, timeout: timeouts.firstByte)
        sniffer.onClose = { [weak self] in self?.outer[id] = nil }
        sniffer.onFirstBytes = { [weak self] data, eof in self?.route(id, conn, data, eof) }
        outer[id] = sniffer
        sniffer.start()
    }

    private func route(_ id: Int, _ conn: NWConnection, _ data: Data, _ eof: Bool) {
        guard let core else { outer[id] = nil; conn.cancel(); return }
        let host = aktarHost(of: conn.endpoint) ?? ""
        if LsSniff.isTLS(data) {
            guard let innerPort, let port = NWEndpoint.Port(rawValue: innerPort) else { outer[id] = nil; conn.cancel(); return }
            let params = NWParameters(tls: nil, tcp: Self.tcpOptions(noDelay: true))
            params.preferNoProxies = true
            let loop = NWConnection(host: .ipv4(.loopback), port: port, using: params)
            let bridge = LsBridge(outer: conn, inner: loop, queue: queue, first: data, firstEOF: eof, timeouts: timeouts)
            bridge.onInnerReady = { [weak self] localPort in self?.routes[localPort] = (id, host) }
            bridge.onClose = { [weak self] localPort in
                guard let self else { return }
                if let localPort, self.routes[localPort]?.owner == id { self.routes[localPort] = nil }
                self.outer[id] = nil
            }
            outer[id] = bridge
            bridge.start()
        } else {
            let c = makeHTTP(conn, core: core, host: host, secure: false)
            c.onClose = { [weak self] in self?.outer[id] = nil }
            outer[id] = c
            c.start(alreadyStarted: true, initial: data, eof: eof)
        }
    }

    private func makeHTTP(_ conn: NWConnection, core: LsReceiverCore, host: String, secure: Bool) -> LsHTTPConnection {
        let required = requiresEncryption
        return LsHTTPConnection(conn: conn, queue: queue, core: core, host: host, idleTimeout: timeouts.idle,
                                rejects: { !secure && required() })
    }
}

private final class ReportOnce: @unchecked Sendable {
    private var done = false
    private let cb: @Sendable (UInt16?) -> Void
    init(_ cb: @escaping @Sendable (UInt16?) -> Void) { self.cb = cb }
    func fire(_ port: UInt16?) { guard !done else { return }; done = true; cb(port) }
}

/// Ilk baytlari bekler (TLS mi duz HTTP mi). Sure dolarsa baglanti kapanir.
final class LsSniffingConnection: LsClosable, @unchecked Sendable {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private let timeout: TimeInterval
    private var timer: DispatchWorkItem?
    private var finished = false
    var onFirstBytes: ((Data, Bool) -> Void)?
    var onClose: (() -> Void)?

    init(conn: NWConnection, queue: DispatchQueue, timeout: TimeInterval) {
        self.conn = conn; self.queue = queue; self.timeout = timeout
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        conn.start(queue: queue)
        let w = DispatchWorkItem { [weak self] in self?.close() }
        timer = w
        queue.asyncAfter(deadline: .now() + timeout, execute: w)
        receive()
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.finished else { return }
            if let data, !data.isEmpty {
                self.finished = true
                self.timer?.cancel(); self.timer = nil
                self.conn.stateUpdateHandler = nil
                let next = self.onFirstBytes
                self.onFirstBytes = nil; self.onClose = nil
                next?(data, complete || error != nil)
            } else if complete || error != nil {
                self.close()
            } else {
                self.receive()
            }
        }
    }

    func close() {
        guard !finished else { return }
        finished = true
        timer?.cancel(); timer = nil
        conn.stateUpdateHandler = nil
        conn.cancel()
        let cb = onClose; onClose = nil; onFirstBytes = nil
        cb?()
    }
}

/// Dis TCP baglantisi <-> ic TLS dinleyicisi. Her yonde sinirli boru hatti: gonderimi bitmemis bayt
/// `maxInflight`'in altindayken bir sonraki okuma hemen baslar (geri basinc korunur, dur-bekle yok);
/// yarim kapanma (FIN) karsi tarafa aktarilir, iki yon de bitince kapanir.
final class LsBridge: LsClosable, @unchecked Sendable {
    private enum Direction { case up, down }
    static let chunk = 1024 * 1024
    /// Yon basina gonderilmeyi bekleyen en cok bayt (bellek tavani).
    static let maxInflight = 4 * 1024 * 1024

    private struct Lane {
        var inflight = 0
        var reading = false
        var eof = false        // kaynaktan EOF / hata alindi; daha fazla okunmaz
    }
    private var lanes: [Direction: Lane] = [.up: Lane(), .down: Lane()]
    private var lastArm: DispatchTime = .now()
    /// Bir yon kapandiktan sonra digerine taninan hareketsizlik suresi.
    private static let halfClosedTimeout: TimeInterval = 30
    /// Hata sonrasi yoldaki son baytlara taninan sure.
    private static let errorGrace: TimeInterval = 0.5

    private let outer: NWConnection
    private let inner: NWConnection
    private let queue: DispatchQueue
    private let timeouts: LsServer.Timeouts
    private var first: Data
    private let firstEOF: Bool
    private var finished: Set<Direction> = []
    private var started = false
    private var closed = false
    private var closing = false
    private var localPort: UInt16?
    private var timer: DispatchWorkItem?
    var onInnerReady: ((UInt16) -> Void)?
    var onClose: ((UInt16?) -> Void)?

    init(outer: NWConnection, inner: NWConnection, queue: DispatchQueue, first: Data, firstEOF: Bool,
         timeouts: LsServer.Timeouts) {
        self.outer = outer; self.inner = inner; self.queue = queue
        self.first = first; self.firstEOF = firstEOF; self.timeouts = timeouts
    }

    func start() {
        outer.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.closeSoon()
            default: break
            }
        }
        inner.stateUpdateHandler = { [weak self] s in
            switch s {
            case .ready: self?.innerReady()
            case .waiting: self?.close()                // loopback'te baglanilamadi
            case .failed, .cancelled: self?.closeSoon()
            default: break
            }
        }
        arm(timeouts.handshake)
        inner.start(queue: queue)
    }

    private func innerReady() {
        guard !closed, !started else { return }
        guard case .hostPort(_, let port)? = inner.currentPath?.localEndpoint else { close(); return }
        started = true
        localPort = port.rawValue
        onInnerReady?(port.rawValue)        // once esleme, sonra ilk bayt
        let data = first
        first = Data()
        touch(force: true)
        forward(.up, data, eof: firstEOF, failed: false)
        pump(.down)
    }

    /// Okuma yoksa, kaynak bitmediyse ve pencerede yer varsa bir sonraki parcayi okur.
    private func pump(_ d: Direction) {
        guard !closed, let lane = lanes[d], !lane.reading, !lane.eof, lane.inflight < Self.maxInflight else { return }
        lanes[d]?.reading = true
        let source = d == .up ? outer : inner
        source.receive(minimumIncompleteLength: 1, maximumLength: Self.chunk) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            self.lanes[d]?.reading = false
            self.forward(d, data, eof: complete, failed: error != nil)
        }
    }

    private func forward(_ d: Direction, _ data: Data?, eof: Bool, failed: Bool) {
        let payload = data.flatMap { $0.isEmpty ? nil : $0 }
        guard payload != nil || eof else {
            if failed { lanes[d]?.eof = true; closeSoon() } else { pump(d) }
            return
        }
        let size = payload?.count ?? 0
        lanes[d]?.inflight += size
        if eof || failed { lanes[d]?.eof = true }
        let target = d == .up ? inner : outer
        // NWConnection gonderimleri verilis sirasiyla iletir; birden cok parca ayni anda yolda olabilir.
        target.send(content: payload, contentContext: eof ? .finalMessage : .defaultMessage, isComplete: true,
                    completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            self.lanes[d]?.inflight -= size
            if error != nil { self.closeSoon(); return }
            if eof {
                self.finished.insert(d)
                if self.finished.count == 2 { self.close() } else { self.touch(force: true) }
            } else if failed {
                self.closeSoon()
            } else {
                self.touch()
                self.pump(d)
            }
        })
        if !eof && !failed { touch(); pump(d) }
    }

    /// Hareketsizlik zamanlayicisini yeniler. Her parcada yeni is ogesi kurmamak icin en cok saniyede bir
    /// (sure 30 sn+ oldugundan 1 sn sapma onemsiz); yarim kapanmada hemen (`force`).
    private func touch(force: Bool = false) {
        guard !closing else { return }
        let now = DispatchTime.now()
        guard force || now.uptimeNanoseconds &- lastArm.uptimeNanoseconds >= 1_000_000_000 else { return }
        lastArm = now
        // HTTP katmaninin kendi hareketsizlik siniri once dolsun diye pay birakilir.
        arm(finished.isEmpty ? timeouts.idle + Self.halfClosedTimeout : Self.halfClosedTimeout)
    }

    private func arm(_ after: TimeInterval) {
        timer?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        timer = w
        queue.asyncAfter(deadline: .now() + after, execute: w)
    }

    private func closeSoon() {
        guard !closed, !closing else { return }
        closing = true
        arm(Self.errorGrace)
    }

    func close() {
        guard !closed else { return }
        closed = true
        timer?.cancel(); timer = nil
        outer.stateUpdateHandler = nil
        inner.stateUpdateHandler = nil
        outer.cancel()
        inner.cancel()
        let cb = onClose; onClose = nil; onInnerReady = nil
        cb?(localPort)
    }
}

/// Tek HTTP baglantisi (duz ya da TLS). Tum islemler sunucunun seri kuyrugundadir.
final class LsHTTPConnection: LsClosable, @unchecked Sendable {
    private enum Mode {
        case head
        case body(Body)
        case waiting            // prepare-upload: kullanici karari bekleniyor
    }

    private final class Body {
        let head: HTTPRequestHead
        var remaining: Int
        var chunk: LsChunkedDecoder?
        var sink: LsUploadSink?
        var json = Data()
        init(head: HTTPRequestHead) {
            self.head = head
            remaining = head.contentLength
            if head.chunked { chunk = LsChunkedDecoder() }
        }
    }

    /// Son yanittan sonra gelen veri bu sure boyunca okunup atilir (hemen kapatmak RST ile yaniti kaybettirebilir).
    private static let linger: TimeInterval = 2

    private let conn: NWConnection
    private let queue: DispatchQueue
    private let core: LsReceiverCore
    private let host: String
    private let idleTimeout: TimeInterval
    /// true: sifresiz baglanti ve "yalniz sifreli" acik; her istek 403.
    private let rejects: () -> Bool
    private var buffer = Data()
    private var mode = Mode.head
    private var closed = false
    private var processing = false
    private var draining = false
    private var finalSent = false
    private var peerEnded = false
    private var idle: DispatchWorkItem?
    private var pendingSession: String?
    var onClose: (() -> Void)?

    init(conn: NWConnection, queue: DispatchQueue, core: LsReceiverCore, host: String, idleTimeout: TimeInterval,
         rejects: @escaping () -> Bool) {
        self.conn = conn; self.queue = queue; self.core = core; self.host = host
        self.idleTimeout = idleTimeout; self.rejects = rejects
    }

    func start(alreadyStarted: Bool, initial: Data = Data(), eof: Bool = false) {
        conn.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        if !alreadyStarted { conn.start(queue: queue) }
        resetIdle()
        if initial.isEmpty && !eof { receive() } else { ingest(initial, complete: eof) }
    }

    func close() {
        guard !closed else { return }
        closed = true
        idle?.cancel(); idle = nil
        conn.stateUpdateHandler = nil
        conn.cancel()
        switch mode {
        case .body(let b): b.sink?.abort()
        case .waiting: if let sid = pendingSession { core.connectionLost(sessionId: sid) }
        case .head: break
        }
        let cb = onClose; onClose = nil
        cb?()
    }

    private func resetIdle() {
        idle?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        idle = w
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: w)
    }

    private func receive() {
        guard !closed else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if error != nil { self.close(); return }
            self.ingest(data ?? Data(), complete: complete)
        }
    }

    private func ingest(_ data: Data, complete: Bool) {
        if !draining {
            if !data.isEmpty { buffer.append(data); resetIdle() }
            process()
        }
        guard !closed else { return }
        if !complete { receive() } else if draining && !finalSent { peerEnded = true } else { close() }
    }

    private func process() {
        guard !processing else { return }
        processing = true
        defer { processing = false }
        while !closed && !draining {
            switch mode {
            case .waiting:
                return
            case .head:
                switch HTTPHeadParser.parse(buffer, allowChunked: true) {
                case .needMore: return
                case .invalid: fail(400); return
                case .head(let h, let consumed):
                    buffer = Data(buffer.dropFirst(consumed))
                    guard begin(h) else { return }
                }
            case .body(let b):
                guard advance(b) else { return }
            }
        }
    }

    private static let encryptionRequired = LsReply.error(403, "Şifreli bağlantı gerekli")

    /// Basliklar okundu: govdeyi nereye alacagimizi belirler. false: baglanti kapanacak ya da yanit verildi.
    private func begin(_ h: HTTPRequestHead) -> Bool {
        if rejects() { reply(Self.encryptionRequired, keepAlive: false); return false }
        let b = Body(head: h)
        if h.method == "POST", h.path == LsConst.api + "/upload" {
            switch core.beginUpload(query: h.query, ip: host, contentLength: h.chunked ? nil : h.contentLength) {
            case .reply(let r): reply(r, keepAlive: false); return false   // govdeyi okumadan kapat
            case .sink(let s): b.sink = s
            }
        } else if !h.chunked, h.contentLength > LsReceiverCore.maxJSONBody {
            fail(413); return false
        }
        mode = .body(b)
        return true
    }

    /// Govdeyi ilerletir. false: daha veri gerek (ya da baglanti kapandi / bekleme).
    private func advance(_ b: Body) -> Bool {
        // Ayar govde surerken acildiysa: kalani yazma.
        if rejects() {
            b.sink?.abort(); b.sink = nil
            mode = .head
            reply(Self.encryptionRequired, keepAlive: false)
            return false
        }
        if var dec = b.chunk {
            if buffer.isEmpty && !dec.finished { return false }
            let parts = dec.feed(buffer)
            buffer = Data()
            if dec.failed { b.sink?.abort(); b.sink = nil; fail(400); return false }
            for p in parts where !p.isEmpty { guard consume(p, b) else { return false } }
            b.chunk = dec
            guard dec.finished else { return false }
            buffer = dec.leftover
        } else {
            let n = min(b.remaining, buffer.count)
            if n > 0 {
                let part = Data(buffer.prefix(n))
                buffer = Data(buffer.dropFirst(n))
                b.remaining -= n
                guard consume(part, b) else { return false }
            }
            guard b.remaining == 0 else { return false }
        }
        return complete(b)
    }

    private func consume(_ part: Data, _ b: Body) -> Bool {
        if let sink = b.sink {
            do { try sink.write(part) } catch {
                b.sink = nil
                fail(error as? AktarYazmaHatasi == .tasma ? 400 : 409)
                return false
            }
        } else {
            b.json.append(part)
            if b.json.count > LsReceiverCore.maxJSONBody { fail(413); return false }
        }
        return true
    }

    /// Govde bitti. true: sonraki istege gec; false: kapandi ya da kullanici karari bekleniyor.
    private func complete(_ b: Body) -> Bool {
        let h = b.head
        if let sink = b.sink {
            mode = .head
            reply(sink.finish(), keepAlive: h.keepAlive)
            return !closed && !draining
        }
        mode = .waiting
        pendingSession = nil
        var answered = false
        core.handle(method: h.method, path: h.path, query: h.query, body: b.json, ip: host) { [weak self] r in
            guard let self, !self.closed else { return }
            answered = true
            self.pendingSession = nil
            self.mode = .head
            if self.rejects() {
                // Karar beklerken ayar acildi: token'lar sifresiz gonderilmez, oturum kapanir.
                if h.path == LsConst.api + "/prepare-upload", r.status == 200, let sid = self.core.sessionID {
                    self.core.cancelByUser(sessionId: sid)
                }
                self.reply(Self.encryptionRequired, keepAlive: false)
                return
            }
            self.reply(r, keepAlive: h.keepAlive)
            if !self.closed { self.process() }   // beklerken gelen veri varsa (ic ice cagri `processing` ile engellenir)
        }
        if !answered { pendingSession = core.sessionID }
        return answered && !closed && !draining
    }

    private func reply(_ r: LsReply, keepAlive: Bool) {
        send(HTTPResponseBuilder.make(status: r.status, contentType: r.contentType, body: r.body, keepAlive: keepAlive),
             closeAfter: !keepAlive)
    }

    private func fail(_ status: Int) {
        mode = .head
        send(HTTPResponseBuilder.make(status: status, keepAlive: false), closeAfter: true)
    }

    private func send(_ data: Data, closeAfter: Bool) {
        guard closeAfter else {
            conn.send(content: data, completion: .contentProcessed { _ in })
            return
        }
        draining = true
        mode = .head
        buffer = Data()
        // `.finalMessage`: yanitin ardindan yazma yonu kapatilir; okuma `linger` boyunca surer.
        conn.send(content: data, contentContext: .finalMessage, isComplete: true,
                  completion: .contentProcessed { [weak self] error in
            guard let self, !self.closed else { return }
            self.finalSent = true
            if error != nil || self.peerEnded { self.close(); return }
            self.queue.asyncAfter(deadline: .now() + Self.linger) { [weak self] in self?.close() }
        })
    }
}
