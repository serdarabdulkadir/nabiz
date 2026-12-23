// Quick Share ag kabugu: NWListener (TCP, sistem portu) + Bonjour duyurusu (_FC9F5ED42C8A._tcp, TXT "n" = endpoint info).
// Her baglanti bir QSSession (NabizCore) ile ozel kuyrukta islenir; olaylar ana is parcacigina QuickShareModel'e gider.
// Belirtim: docs/protokol.md bolum 20.
import Foundation
import Network
import NabizCore

final class QuickShareServer: @unchecked Sendable {
    struct Events: Sendable {
        var offer: @Sendable (String, QSOffer) -> Void
        var progress: @Sendable (String, Int64) -> Void
        var fileDone: @Sendable (String, URL) -> Void
        var text: @Sendable (String, QSTextMeta, String) -> Void
        var end: @Sendable (String, QSEnd) -> Void
        var listenFailed: @Sendable (String) -> Void
    }

    private final class Client {
        let conn: NWConnection
        let session: QSSession
        let ip: String
        var timer: DispatchSourceTimer?
        init(conn: NWConnection, session: QSSession, ip: String) { self.conn = conn; self.session = session; self.ip = ip }
    }

    let queue = DispatchQueue(label: "nabiz.quickshare")
    private var listener: NWListener?
    private var clients: [String: Client] = [:]
    private var events: Events?

    /// Ayni anda en cok iki oturum (biri onay beklerken ikinci gonderen).
    static let maxClients = 2
    static let keepAliveSeconds = 10
    /// Sifreli kanal kurulana kadar tanınan sure (UKEY2 + baglanti yaniti); dolunca oturum kapanir.
    static let handshakeSeconds = 30

    func start(deviceName: String, events: Events) {
        queue.async { [self] in
            guard listener == nil else { return }
            self.events = events
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            guard let l = try? NWListener(using: params) else { events.listenFailed(String(localized: "Quick Share dinleyicisi açılamadı")); return }
            let endpointId = QSAdvert.randomEndpointId()
            var txt = NWTXTRecord()
            txt["n"] = QSAdvert.webSafeBase64(QSAdvert.endpointInfo(deviceName: deviceName))
            l.service = NWListener.Service(name: QSAdvert.serviceName(endpointId: endpointId),
                                           type: QSAdvert.serviceType, txtRecord: txt)
            l.stateUpdateHandler = { [weak self] state in
                if case .failed(let e) = state {
                    self?.events?.listenFailed(String(localized: "Quick Share dinleyicisi durdu: \(e.localizedDescription)"))
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            listener = l
            l.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel(); listener = nil
            for (_, c) in clients { c.session.cancelByUser(); close(c) }
            clients = [:]
        }
    }

    func decide(_ sid: String, accept: Bool, destination: URL?, status: Int? = nil) {
        queue.async { [self] in clients[sid]?.session.decide(accept: accept, destination: destination, status: status) }
    }

    func cancel(_ sid: String) {
        queue.async { [self] in clients[sid]?.session.cancelByUser() }
    }

    // MARK: Ic (kuyrukta)

    private func accept(_ conn: NWConnection) {
        guard clients.count < Self.maxClients, let ev = events else { conn.cancel(); return }
        // IP basina tek el sikisma: ayni adresin onceki baglantisi sifreli kanali kurmadan yenisi kabul edilmez.
        let ip = Self.hostOf(conn.endpoint)
        let yarim = clients.values.filter { !$0.session.isEncrypted }.map(\.ip)
        guard QSElSikismaKapisi.izinli(ip: ip, elSikismadakiler: yarim) else { conn.cancel(); return }
        let sid = UUID().uuidString.lowercased()
        let cb = QSSessionCallbacks(
            send: { [weak conn] data in conn?.send(content: data, completion: .contentProcessed { _ in }) },
            offer: { ev.offer(sid, $0) },
            progress: { ev.progress(sid, $0) },
            fileDone: { ev.fileDone(sid, $0) },
            text: { ev.text(sid, $0, $1) },
            end: { [weak self] end in
                ev.end(sid, end)
                // Son cercevelerin gitmesi icin kisa bekle, sonra kapat (gonderen cogu zaman once kapatir).
                self?.queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.drop(sid) }
            })
        let c = Client(conn: conn, session: QSSession(sessionId: sid, callbacks: cb), ip: ip)
        clients[sid] = c
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.peerGone(sid)
            default: break
            }
        }
        conn.start(queue: queue)
        receive(sid)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .seconds(Self.keepAliveSeconds), repeating: .seconds(Self.keepAliveSeconds))
        t.setEventHandler { [weak self] in self?.clients[sid]?.session.tick() }
        t.resume()
        c.timer = t
        // El sikisma suresi: sifreli kanal 30 sn icinde kurulmazsa oturum kapanir.
        queue.asyncAfter(deadline: .now() + .seconds(Self.handshakeSeconds)) { [weak self] in
            guard let c = self?.clients[sid], !c.session.isEncrypted else { return }
            c.session.handshakeTimedOut()
        }
    }

    private static func hostOf(_ e: NWEndpoint) -> String {
        if case .hostPort(let host, _) = e {
            let s = "\(host)"
            return String(s.split(separator: "%").first ?? Substring(s))
        }
        return "\(e)"
    }

    private func receive(_ sid: String) {
        guard let c = clients[sid] else { return }
        c.conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self, let c = self.clients[sid] else { return }
            if let data, !data.isEmpty { c.session.receive(data) }
            if done || error != nil { self.peerGone(sid); return }
            self.receive(sid)
        }
    }

    private func peerGone(_ sid: String) {
        guard let c = clients[sid] else { return }
        c.session.peerClosed()
        drop(sid)
    }

    private func drop(_ sid: String) {
        guard let c = clients.removeValue(forKey: sid) else { return }
        close(c)
    }

    private func close(_ c: Client) {
        c.timer?.cancel(); c.timer = nil
        c.conn.stateUpdateHandler = nil
        c.conn.cancel()
    }
}
