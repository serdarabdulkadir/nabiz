import Foundation
import CryptoKit

// Acil uzak masaustu misafir baglantisi (izle.html `ac` / `al` / `girdi`): URLSessionWebSocketTask, 20 sn "ping",
// koparsa 2 sn sonra yeniden baglanir (kes ile kapatilana dek). Gonderimler sirali tek kuyruktan cikar.
// Kare akisi kontrolu (onay "a") cagirana aittir: kare cizilince `gonder(.onay)`.
// Role hiz siniri: atilabilir mesajlar (ses, fare hareketi, teker) son 1 sn'de 56'yi gecince gonderilmez.

public enum AcilUzakDurum: Equatable, Sendable {
    case bagliDegil
    case baglaniyor
    /// Role'ye bagli, host henuz yok.
    case roleBagli
    case bagli
    case hostYok
    case koptu
    case kesildi
}

public final class AcilUzakIstemci: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    /// Tum ag olaylari bu seri kuyrukta calisir.
    public let queue = DispatchQueue(label: "nabiz.acil-uzak", qos: .userInitiated)
    private let kod: AcilUzakKod
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var kuyruk: [URLSessionWebSocketTask.Message] = []
    private var gonderiyor = false
    private var ping: DispatchSourceTimer?
    private var kapatiliyor = false
    private var hostVar = false
    private var kota = AcilUzakKota()
    /// Son bildirilen sesli konusma durumu; host yeniden gelince tekrar yollanir.
    private var sesHal: (acik: Bool, mik: Bool)?

    /// Seri kuyruktan cagrilir.
    public var onDurum: (@Sendable (AcilUzakDurum) -> Void)?
    public var onKare: (@Sendable (_ genislik: Int, _ yukseklik: Int, _ jpeg: Data) -> Void)?
    public var onBilgi: (@Sendable (String) -> Void)?
    /// Gelen PCM (seri kuyruk; ses is parcacigina aktarilmali).
    public var onSes: (@Sendable (Data) -> Void)?
    public var onMik: (@Sendable (_ acik: Bool, _ hata: String?) -> Void)?

    public init(kod: AcilUzakKod) {
        self.kod = kod
        super.init()
        let q = OperationQueue()
        q.underlyingQueue = queue
        q.maxConcurrentOperationCount = 1
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: q)
    }

    public func baslat() { queue.async { self.ac() } }

    /// Host'a "kes" yollar, kisa sure sonra kapatir (izle.html: 300 ms).
    public func kes() {
        queue.async {
            guard !self.kapatiliyor else { return }
            self.kapatiliyor = true
            self.yolla(.kes)
            self.queue.asyncAfter(deadline: .now() + 0.3) { self.kapat() }
        }
    }

    /// Host'a haber vermeden kapatir.
    public func durdur() {
        queue.async {
            self.kapatiliyor = true
            self.kapat()
        }
    }

    public func gonder(_ g: AcilUzakGirdi) { queue.async { self.yolla(g) } }

    /// Sesli konusma durumunu host'a bildirir (acinca, mikrofon degisince, kapatinca).
    public func sesDurumu(acik: Bool, mik: Bool) {
        queue.async {
            self.sesHal = (acik, mik)
            self.yolla(.ses(acik: acik, mik: mik))
        }
    }

    /// Mikrofon paketi (tur 4). Atilabilir: kota dolarsa ya da host yoksa gitmez.
    public func gonderSes(_ pcm: Data) {
        queue.async {
            guard self.hostVar, !pcm.isEmpty, pcm.count <= AcilUzakSabit.sesMaksBayt else { return }
            self.yollaHam(Data([4]) + pcm, atilabilir: true)
        }
    }

    // MARK: Baglanti (seri kuyruk)

    private func ac() {
        guard !kapatiliyor, let session else { return }
        hostVar = false
        onDurum?(.baglaniyor)
        var req = URLRequest(url: kod.url)
        req.timeoutInterval = 20
        let t = session.webSocketTask(with: req)
        t.maximumMessageSize = 2 << 20
        task = t
        t.resume()
        al(t)
    }

    private func kapat() {
        ping?.cancel(); ping = nil
        let t = task
        task = nil
        kuyruk = []; gonderiyor = false
        t?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        session = nil
        onDurum?(.kesildi)
    }

    private func al(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] sonuc in
            guard let self else { return }
            self.queue.async {
                guard t === self.task else { return }
                switch sonuc {
                case .success(.data(let d)): self.ikili(d); self.al(t)
                case .success(.string(let s)): self.metin(s); self.al(t)
                case .success: self.al(t)
                case .failure: self.koptu(t)
                }
            }
        }
    }

    private func metin(_ s: String) {
        guard s != "pong", let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tur = o["t"] as? String else { return }
        if tur == "host-var" {
            hostVar = true
            onDurum?(.bagli)
            yolla(.merhaba)
            if let h = sesHal { yolla(.ses(acik: h.acik, mik: h.mik)) }
        } else if tur == "host-yok" {
            hostVar = false
            onDurum?(.hostYok)
        }
    }

    private func ikili(_ v: Data) {
        guard let duz = AcilUzakKripto.coz(v, anahtar: kod.anahtar), let g = AcilUzakGelen(duz: duz) else { return }
        switch g {
        case .bilgi(let s):
            onBilgi?(s)
        case .ses(let pcm):
            onSes?(pcm)
        case .mik(let acik, let hata):
            onMik?(acik, hata)
        case .kare(let w, let h, let jpeg):
            if !hostVar { hostVar = true; onDurum?(.bagli) }
            onKare?(w, h, jpeg)
        }
    }

    private func koptu(_ t: URLSessionWebSocketTask) {
        guard t === task else { return }
        task = nil
        t.cancel(with: .abnormalClosure, reason: nil)
        kuyruk = []; gonderiyor = false
        ping?.cancel(); ping = nil
        hostVar = false
        guard !kapatiliyor else { return }
        onDurum?(.koptu)
        queue.asyncAfter(deadline: .now() + AcilUzakSabit.yenidenBaglan) { [weak self] in self?.ac() }
    }

    private func yolla(_ g: AcilUzakGirdi) { yollaHam(g.yuk(), atilabilir: g.atilabilir) }

    private func yollaHam(_ duz: Data, atilabilir: Bool) {
        guard task != nil, kota.izin(atilabilir: atilabilir, simdi: ProcessInfo.processInfo.systemUptime),
              let c = try? AcilUzakKripto.sifrele(duz, anahtar: kod.anahtar) else { return }
        kuyruk.append(.data(c))
        pompala()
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
        s.schedule(deadline: .now() + AcilUzakSabit.pingAraligi, repeating: AcilUzakSabit.pingAraligi)
        s.setEventHandler { [weak self] in
            guard let self, self.task != nil else { return }
            self.kuyruk.append(.string("ping"))
            self.pompala()
        }
        ping = s
        s.resume()
    }

    // MARK: URLSessionWebSocketDelegate (delegate kuyrugu = seri kuyruk)

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === task else { return }
        onDurum?(.roleBagli)
        yolla(.merhaba)
        pingBaslat()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        koptu(webSocketTask)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let t = task as? URLSessionWebSocketTask { koptu(t) }
    }
}
