// Ag kabugu: NWListener (TCP, Bonjour _nabiz._tcp), TCP_NODELAY, es basina 1 aktif baglanti + adaylar (EsSlotlari).
// Protokol mantigi EsYonetici/PeerSession'da.
import Foundation
import Network
import NabizCore

@MainActor
final class PeerServer {
    static let serviceType = "_nabiz._tcp"
    /// Sabit tercih edilen port (docs/protokol.md); doluysa sistem portu.
    static let preferredPort: UInt16 = 47821

    /// (id, uzak odanin esi; yerel baglantida nil)
    var onOpen: ((Int, Data?) -> Void)?
    var onData: ((Int, Data) -> Void)?
    /// (id, aktif oturumsa esin anahtari)
    var onClose: ((Int, Data?) -> Void)?
    /// nil = dinliyor; aksi halde hata metni.
    var onListenState: ((String?) -> Void)?

    private var listener: NWListener?
    private var conns: [Int: NWConnection] = [:]
    /// Uzak oda sanal baglantilari (docs/protokol.md bolum 17): ayni kimlik / slot kurallari, TCP yerine cerceve gonder / al.
    private var virtuals: [Int: UzakAkis] = [:]
    private(set) var slots = EsSlotlari()
    private var nextId = 1
    private var txt: (name: String, deviceId: String)?
    private var stopped = true
    private var usedFallbackPort = false
    /// Basarisiz el sikisma siniri (adres basina) ve henuz aktif olmamis adaylarin adresleri.
    private var elSikisma = ElSikismaSiniri()
    private var adayAdres: [Int: String] = [:]
    private static func simdi() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start(name: String, deviceId: String) {
        txt = (name, deviceId)
        stopped = false
        startListener()
    }

    func stop() {
        stopped = true
        listener?.cancel(); listener = nil
        closeAll()
    }

    /// Dinlenen TCP portu (Bonjour / UDP kesif yaniti icin); dinlemiyorsa nil.
    var tcpPort: UInt16? { listener?.port?.rawValue }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true            // Nagle kapali: kucuk cerceveler gecikmeden gider
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        return NWParameters(tls: nil, tcp: tcp)
    }

    private func startListener() {
        guard !stopped, listener == nil, let txt else { return }
        do {
            let l: NWListener
            if !usedFallbackPort, let port = NWEndpoint.Port(rawValue: Self.preferredPort) {
                do { l = try NWListener(using: Self.parameters(), on: port) }
                catch { usedFallbackPort = true; l = try NWListener(using: Self.parameters()) }
            } else {
                l = try NWListener(using: Self.parameters())
            }
            var record = NWTXTRecord()
            record["ad"] = txt.name
            record["surum"] = "1"
            record["id"] = txt.deviceId
            l.service = NWListener.Service(name: txt.name, type: Self.serviceType, txtRecord: record)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerState(state, from: l) }
            }
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in self?.accept(conn) }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            onListenState?(error.localizedDescription)
            scheduleRestart()
        }
    }

    private func listenerState(_ state: NWListener.State, from l: NWListener) {
        guard l === listener else { return }
        switch state {
        case .ready: onListenState?(nil)
        case .failed(let e):
            onListenState?(e.localizedDescription)
            l.cancel(); listener = nil
            if !usedFallbackPort { usedFallbackPort = true; startListener(); return }   // sabit port dolu: sistem portu
            scheduleRestart()
        default: break
        }
    }

    private func scheduleRestart() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.startListener()
        }
    }

    private func accept(_ conn: NWConnection) {
        let id = nextId; nextId += 1
        let adres = aktarHost(of: conn.endpoint)
        // Son 10 sn'de 5'ten fazla basarisiz el sikisma yapan adres 30 sn geri cevrilir.
        if let adres, elSikisma.engelli(adres, simdi: Self.simdi()) {
            conn.start(queue: .main); conn.cancel(); return
        }
        // Aday yeri yoksa (hepsi pinli / kod bekliyor) hemen kapat (beklemede birakma): start + cancel.
        switch slots.opened(id) {
        case .aday: break
        case .devral(let eski): connectionEnded(eski)
        case .reddet:
            conn.start(queue: .main)
            conn.cancel()
            return
        }
        if let adres { adayAdres[id] = adres }
        conns[id] = conn
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed, .cancelled: self?.connectionEnded(id)
                default: break
                }
            }
        }
        conn.start(queue: .main)
        onOpen?(id, nil)
        receiveLoop(id: id, conn: conn)
    }

    /// Uzak oda: ilk mesaji `hs` olan sanal akis aday baglanti olarak girer (aday doluysa hemen kapatilir).
    func acceptVirtual(_ akis: UzakAkis, es: Data) {
        let id = nextId; nextId += 1
        switch slots.opened(id) {
        case .aday: break
        case .devral(let eski): connectionEnded(eski)
        case .reddet: akis.kapat(); return
        }
        virtuals[id] = akis
        akis.onYuk = { [weak self] yuk in MainActor.assumeIsolated { self?.virtualData(id, yuk) } }
        akis.onKapandi = { [weak self] in MainActor.assumeIsolated { self?.connectionEnded(id) } }
        onOpen?(id, es)
    }

    /// Sanal akistan gelen yuk, TCP gibi uzunluk onekli cerceveye sarilip ayni yola verilir.
    private func virtualData(_ id: Int, _ yuk: Data) {
        guard virtuals[id] != nil else { return }
        guard let framed = try? PeerFrame.encode(yuk) else { connectionEnded(id); return }
        onData?(id, framed)
    }

    func isRemote(_ id: Int) -> Bool { virtuals[id] != nil }

    private func receiveLoop(id: Int, conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, self.conns[id] != nil else { return }
                if let data, !data.isEmpty { self.onData?(id, data) }
                guard self.conns[id] != nil else { return }   // onData oturumu kapatmis olabilir
                if isComplete || error != nil { self.connectionEnded(id); return }
                self.receiveLoop(id: id, conn: conn)
            }
        }
    }

    private func connectionEnded(_ id: Int) {
        // Aktif olmadan kapanan aday: basarisiz el sikisma sayilir.
        if let adres = adayAdres.removeValue(forKey: id) { elSikisma.basarisiz(adres, simdi: Self.simdi()) }
        if let akis = virtuals.removeValue(forKey: id) {
            akis.onYuk = nil; akis.onKapandi = nil
            akis.kapat()   // yeni akis degilse 0xFF 0x00 gider; misafir ayrildiysa etkisiz
            onClose?(id, slots.closed(id))
            return
        }
        guard let conn = conns.removeValue(forKey: id) else { return }
        conn.cancel()
        let es = slots.closed(id)
        onClose?(id, es)
    }

    /// Aday dogrulandi: aktif olur, AYNI esin eski baglantisi sessizce kapatilir (onClose cagrilmaz).
    func promote(_ id: Int, anahtar: Data) -> (promoted: Bool, replaced: Int?) {
        let r = slots.promote(id, anahtar: anahtar)
        if r.promoted { adayAdres[id] = nil }
        if let old = r.replaced { sessizKapat(old) }
        return r
    }

    /// onClose cagirmadan kapat (yerine yenisi gelen oturum).
    func sessizKapat(_ id: Int) {
        slots.closed(id)
        adayAdres[id] = nil
        if let conn = conns.removeValue(forKey: id) { conn.cancel() }
        if let akis = virtuals.removeValue(forKey: id) {
            akis.onYuk = nil; akis.onKapandi = nil; akis.kapat()
        }
    }

    func pinliIsaretle(_ id: Int) { slots.pinliIsaretle(id) }
    func kodPenceresiAc(_ id: Int, kapasiteVar: Bool) -> Bool { slots.kodPenceresiAc(id, kapasiteVar: kapasiteVar) }

    func send(_ data: Data, to id: Int) {
        if let akis = virtuals[id] {
            if data.count > 4 { akis.gonder(Data(data.dropFirst(4))) }   // sanal akis: uzunluk oneki yok
            return
        }
        conns[id]?.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Baglanan tarafin adresi (Aktar veri baglantisini ayni cihaza baglamak icin); bilinmiyorsa nil.
    func remoteHost(of id: Int) -> String? { conns[id].flatMap { aktarHost(of: $0.endpoint) } }

    func close(_ id: Int) { connectionEnded(id) }

    func closeAll() { for id in Array(conns.keys) + Array(virtuals.keys) { connectionEnded(id) } }
}
