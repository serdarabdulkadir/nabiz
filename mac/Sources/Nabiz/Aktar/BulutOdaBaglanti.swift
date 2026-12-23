// Bulut oda host baglantisi: URLSessionWebSocketTask ile wss://<site>/ws/<oda>?r=h; belirtec `Sec-WebSocket-Protocol: nabiz.<token>` basliginda.
// Oturum boyunca acik tutulur; koparsa 1/2/5/10 sn geri cekilmeyle yeniden baglanir, 30 sn'de bir "ping".
// Gonderimler sirali tek kuyruktan cikar. Protokol NabizCore.BulutOdaHub'da; docs/protokol.md bolum 16.
import Foundation
import NabizCore

final class BulutOdaBaglanti: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    /// Hub ve tum ag olaylari bu seri kuyrukta calisir.
    let queue = DispatchQueue(label: "nabiz.bulut", qos: .userInitiated)
    private let url: URL
    /// `nabiz.<token>` alt protokolu (belirtec URL yerine baslikta).
    private let protokol: String
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var hub: BulutOdaHub?
    private var deneme = 0
    private var kapali = false
    private var kuyruk: [URLSessionWebSocketTask.Message] = []
    private var gonderiyor = false
    private var ping: DispatchSourceTimer?
    /// Bagli / kopuk degisimi (seri kuyruktan cagrilir).
    var onDurum: (@Sendable (Bool) -> Void)?

    private static let gecikmeler: [Double] = [1, 2, 5, 10]

    init(url: URL, protokol: String) {
        self.protokol = protokol
        self.url = url
        super.init()
        let q = OperationQueue()
        q.underlyingQueue = queue
        q.maxConcurrentOperationCount = 1
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
    }

    func start(hub: BulutOdaHub) {
        queue.async {
            self.hub = hub
            self.baglan()
        }
    }

    func stop() {
        queue.async {
            self.kapali = true
            self.ping?.cancel(); self.ping = nil
            self.task?.cancel(with: .goingAway, reason: nil)
            self.task = nil
            self.kuyruk = []
            self.session?.invalidateAndCancel()
            self.session = nil
            self.hub = nil
        }
    }

    /// Hub'dan giden cerceve (seri kuyruktan).
    func send(_ data: Data) {
        guard task != nil, !kapali else { return }
        kuyruk.append(.data(data))
        pompala()
    }

    // MARK: Baglanti

    private func baglan() {
        guard !kapali, let session else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue(protokol, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let t = session.webSocketTask(with: req)
        t.maximumMessageSize = 2 << 20
        task = t
        t.resume()
        al(t)
    }

    private func al(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard t === self.task else { return }
                switch result {
                case .success(.data(let d)): self.hub?.ikili(d); self.al(t)
                case .success(.string(let s)): if s != "pong" { self.hub?.metin(s) }; self.al(t)
                case .success: self.al(t)
                case .failure: self.koptu(t)
                }
            }
        }
    }

    private func koptu(_ t: URLSessionWebSocketTask) {
        guard t === task else { return }
        task = nil
        t.cancel(with: .abnormalClosure, reason: nil)
        kuyruk = []; gonderiyor = false
        ping?.cancel(); ping = nil
        hub?.koptu()
        onDurum?(false)
        guard !kapali else { return }
        let g = Self.gecikmeler[min(deneme, Self.gecikmeler.count - 1)]
        deneme += 1
        queue.asyncAfter(deadline: .now() + g) { [weak self] in self?.baglan() }
    }

    private func pompala() {
        guard !gonderiyor, let t = task, !kuyruk.isEmpty else { return }
        gonderiyor = true
        let m = kuyruk.removeFirst()
        t.send(m) { [weak self] err in
            guard let self else { return }
            self.queue.async {
                guard t === self.task else { return }
                self.gonderiyor = false
                if err != nil { self.koptu(t) } else { self.pompala() }
            }
        }
    }

    private func pingBaslat() {
        ping?.cancel()
        let s = DispatchSource.makeTimerSource(queue: queue)
        s.schedule(deadline: .now() + 30, repeating: 30)
        s.setEventHandler { [weak self] in
            guard let self, self.task != nil else { return }
            self.kuyruk.append(.string("ping"))
            self.pompala()
        }
        ping = s
        s.resume()
    }

    // MARK: URLSessionWebSocketDelegate (delegate kuyrugu = seri kuyruk)

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === task else { return }
        deneme = 0
        pingBaslat()
        onDurum?(true)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        koptu(webSocketTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let t = task as? URLSessionWebSocketTask { koptu(t) }
    }
}
