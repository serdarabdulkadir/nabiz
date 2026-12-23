// Uzak oda host baglantisi (docs/protokol.md bolum 17): wss://<site>/ws/<oda>?r=h; belirtec `Sec-WebSocket-Protocol: nabiz.<token>` basliginda.
// Bulut oda kalibi (BulutOdaBaglanti) ama AYRI nesne: baska oda, baska yasam dongusu. Eslesmis telefon + "Uzaktan erisim" acikken
// surekli acik; koparsa 1/2/5/10/30 sn geri cekilme, 30 sn'de bir "ping", ag degisince `sifirla()`.
// Ag olaylari kendi seri kuyrugunda islenir; geri cagrilar ANA kuyruga siralanarak iletilir (sira korunur).
import Foundation

final class UzakOdaBaglanti: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "nabiz.uzak", qos: .userInitiated)
    private let url: URL
    /// `nabiz.<token>` alt protokolu (belirtec URL yerine baslikta).
    private let protokol: String
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var deneme = 0
    private var kapali = false
    private var nesil = 0   // bekleyen yeniden baglanma zamanlayicisini gecersiz kilar
    private var kuyruk: [(URLSessionWebSocketTask.Message, (@Sendable (Bool) -> Void)?)] = []
    private var gonderiyor = false
    private var ping: DispatchSourceTimer?

    /// Asagidaki geri cagrilar ANA kuyrukta calisir.
    var onIkili: (@Sendable (Data) -> Void)?
    var onMetin: (@Sendable (String) -> Void)?
    var onDurum: (@Sendable (Bool) -> Void)?

    static let gecikmeler: [Double] = [1, 2, 5, 10, 30]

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

    func start() { queue.async { self.baglan() } }

    func stop() {
        queue.async {
            self.kapali = true
            self.nesil += 1
            self.ping?.cancel(); self.ping = nil
            self.task?.cancel(with: .goingAway, reason: nil)
            self.task = nil
            self.bosalt(basarili: false)
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }

    /// Ag degisti: geri cekilme sifirlanir; bagli degilse hemen denenir.
    func sifirla() {
        queue.async {
            guard !self.kapali else { return }
            self.deneme = 0
            if self.task == nil { self.nesil += 1; self.baglan() }
        }
    }

    /// Her thread'den cagrilabilir. `tamam`: soket yazimi bitti mi (ana kuyrukta cagrilmaz; cagiran kendi kuyruguna alir).
    func send(_ data: Data, tamam: (@Sendable (Bool) -> Void)? = nil) {
        queue.async {
            guard self.task != nil, !self.kapali else { tamam?(false); return }
            self.kuyruk.append((.data(data), tamam))
            self.pompala()
        }
    }

    // MARK: Baglanti

    private func baglan() {
        guard !kapali, task == nil, let session else { return }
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
                case .success(.data(let d)):
                    let f = self.onIkili
                    DispatchQueue.main.async { f?(d) }
                    self.al(t)
                case .success(.string(let s)):
                    if s != "pong" { let f = self.onMetin; DispatchQueue.main.async { f?(s) } }
                    self.al(t)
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
        bosalt(basarili: false)
        ping?.cancel(); ping = nil
        let d = onDurum
        DispatchQueue.main.async { d?(false) }
        guard !kapali else { return }
        let g = Self.gecikmeler[min(deneme, Self.gecikmeler.count - 1)]
        deneme += 1
        nesil += 1
        let n = nesil
        queue.asyncAfter(deadline: .now() + g) { [weak self] in
            guard let self, n == self.nesil else { return }
            self.baglan()
        }
    }

    private func bosalt(basarili: Bool) {
        let bekleyen = kuyruk
        kuyruk = []; gonderiyor = false
        for (_, tamam) in bekleyen { tamam?(basarili) }
    }

    private func pompala() {
        guard !gonderiyor, let t = task, !kuyruk.isEmpty else { return }
        gonderiyor = true
        let (m, tamam) = kuyruk.removeFirst()
        t.send(m) { [weak self] err in
            guard let self else { tamam?(false); return }
            self.queue.async {
                guard t === self.task else { tamam?(false); return }
                self.gonderiyor = false
                tamam?(err == nil)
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
            self.kuyruk.append((.string("ping"), nil))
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
        let d = onDurum
        DispatchQueue.main.async { d?(true) }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        koptu(webSocketTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let t = task as? URLSessionWebSocketTask { koptu(t) }
    }
}
