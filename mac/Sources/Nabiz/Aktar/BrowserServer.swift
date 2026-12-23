// Tarayicidan aktar: yerel HTTP sunucusu (Network.framework NWListener, port 47824; doluysa sistem portu).
// Elle HTTP/1.1: keep-alive, Content-Length (chunked yok). Her istek govdesi (en cok 1 MiB + 4 KB) bellege alinir,
// BrowserHub parcayi hemen sifre cozup diske akisla yazar; buyuk dosya bellekte birikmez. docs/protokol.md bolum 14.
import Foundation
import Network
import NabizCore

final class BrowserServer: @unchecked Sendable {
    static let preferredPort: UInt16 = 47824
    static let maxConnections = 64

    /// Hub ve tum baglantilar bu tek seri kuyrukta calisir.
    let queue = DispatchQueue(label: "nabiz.browser", qos: .userInitiated)
    private var listener: NWListener?
    private var hub: BrowserHub?
    private var conns: [ObjectIdentifier: BrowserHTTPConnection] = [:]
    private var usedFallback = false
    private var reported = false

    /// Dinlemeye baslar; hazir olunca portu (basarisizsa nil) bir kez bildirir.
    func start(hub: BrowserHub, completion: @escaping @Sendable (UInt16?) -> Void) {
        queue.async {
            self.stopLocked()
            self.hub = hub
            self.usedFallback = false
            self.reported = false
            self.listen(completion)
        }
    }

    func stop() { queue.async { self.stopLocked() } }

    private func stopLocked() {
        listener?.cancel(); listener = nil
        for c in conns.values { c.close() }
        conns = [:]
        hub = nil
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        return NWParameters(tls: nil, tcp: tcp)
    }

    private func listen(_ completion: @escaping @Sendable (UInt16?) -> Void) {
        do {
            let l: NWListener
            if !usedFallback, let p = NWEndpoint.Port(rawValue: Self.preferredPort) {
                do { l = try NWListener(using: Self.parameters(), on: p) }
                catch { usedFallback = true; l = try NWListener(using: Self.parameters()) }
            } else {
                l = try NWListener(using: Self.parameters())
            }
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self, let l, l === self.listener else { return }
                switch state {
                case .ready:
                    if !self.reported { self.reported = true; completion(l.port?.rawValue) }
                case .failed:
                    l.cancel(); self.listener = nil
                    if !self.usedFallback { self.usedFallback = true; self.listen(completion) }
                    else if !self.reported { self.reported = true; completion(nil) }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            listener = l
            l.start(queue: queue)
        } catch {
            if !reported { reported = true; completion(nil) }
        }
    }

    private func accept(_ nw: NWConnection) {
        guard let hub, conns.count < Self.maxConnections else { nw.cancel(); return }
        let c = BrowserHTTPConnection(conn: nw, queue: queue, hub: hub)
        let id = ObjectIdentifier(c)
        c.onClose = { [weak self] in self?.conns[id] = nil }
        conns[id] = c
        c.start()
    }
}

/// Tek HTTP baglantisi (keep-alive). Tum islemler sunucunun seri kuyrugundadir.
final class BrowserHTTPConnection: @unchecked Sendable {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private let hub: BrowserHub
    private let host: String?
    private var buffer = Data()
    private var head: HTTPRequestHead?
    private var closed = false
    private var idle: DispatchWorkItem?
    var onClose: (() -> Void)?

    private static let idleTimeout: TimeInterval = 120

    init(conn: NWConnection, queue: DispatchQueue, hub: BrowserHub) {
        self.conn = conn; self.queue = queue; self.hub = hub
        host = aktarHost(of: conn.endpoint)
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        conn.start(queue: queue)
        resetIdle()
        receive()
    }

    func close() {
        guard !closed else { return }
        closed = true
        idle?.cancel(); idle = nil
        conn.stateUpdateHandler = nil
        conn.cancel()
        let cb = onClose; onClose = nil
        cb?()
    }

    private func resetIdle() {
        idle?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        idle = w
        queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: w)
    }

    private func receive() {
        guard !closed else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty { self.buffer.append(data); self.resetIdle() }
            if error != nil { self.close(); return }
            self.process()
            if complete { self.close() } else { self.receive() }
        }
    }

    private func process() {
        while !closed {
            if head == nil {
                switch HTTPHeadParser.parse(buffer) {
                case .needMore: return
                case .invalid: respond(400, keepAlive: false); return
                case .head(let h, let consumed):
                    guard h.contentLength <= BrowserHub.maxBody else { respond(413, keepAlive: false); return }
                    buffer = Data(buffer.dropFirst(consumed))
                    head = h
                }
            }
            guard let h = head, buffer.count >= h.contentLength else { return }
            let body = Data(buffer.prefix(h.contentLength))
            buffer = Data(buffer.dropFirst(h.contentLength))
            head = nil
            let reply = hub.handle(BrowserRequest(head: h, body: body, host: host))
            let bytes = HTTPResponseBuilder.make(status: reply.status, contentType: reply.contentType,
                                                 body: h.method == "HEAD" ? Data() : reply.body, keepAlive: h.keepAlive)
            send(bytes, closeAfter: !h.keepAlive)
        }
    }

    private func respond(_ status: Int, keepAlive: Bool) {
        send(HTTPResponseBuilder.make(status: status, keepAlive: keepAlive), closeAfter: !keepAlive)
    }

    private func send(_ data: Data, closeAfter: Bool) {
        conn.send(content: data, completion: .contentProcessed { [weak self] _ in
            if closeAfter { self?.close() }
        })
        if closeAfter { buffer = Data(); head = nil }
    }
}
