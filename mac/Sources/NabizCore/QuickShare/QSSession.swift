import Foundation

// Quick Share alici oturumu (ag yok, tek kuyrukta kullanilir). Sira (google/nearby base_pcp_handler.cc,
// encryption_runner.cc, base_endpoint_channel.cc, sharing/paired_key_verification_runner.cc, incoming_share_session.cc):
// 1. duz ConnectionRequest  2. UKEY2 ClientInit -> ServerInit  3. ClientFinished  4. iki taraf duz ConnectionResponse
// 5. bundan sonra her cerceve D2D sifreli; Sharing cerceveleri BYTES payload olarak gelir / gider:
//    PairedKeyEncryption (iki yonlu) -> PairedKeyResult (iki yonlu) -> Introduction -> kullanici karari ->
//    ConnectionResponse(ACCEPT / REJECT) -> FILE / BYTES payload parcalari.
// Belirtim: docs/protokol.md bolum 20.

public struct QSOffer: Sendable {
    public let senderName: String
    public let pin: String
    public let files: [QSFileMeta]
    public let texts: [QSTextMeta]
    /// Bildirilen toplam bayt (tasmada Int64.max'e doyar; coker degil).
    public var total: Int64 {
        var t: Int64 = 0
        for n in files.map(\.size) + texts.map(\.size) {
            let (r, o) = t.addingReportingOverflow(max(0, n))
            if o { return Int64.max }
            t = r
        }
        return t
    }
}

public enum QSEnd: Equatable, Sendable {
    case done
    case rejected
    case cancelledByPeer
    case failed(String)
}

public struct QSSessionCallbacks: Sendable {
    public var send: @Sendable (Data) -> Void
    public var offer: @Sendable (QSOffer) -> Void
    public var progress: @Sendable (Int64) -> Void
    public var fileDone: @Sendable (URL) -> Void
    public var text: @Sendable (QSTextMeta, String) -> Void
    public var end: @Sendable (QSEnd) -> Void

    public init(send: @escaping @Sendable (Data) -> Void, offer: @escaping @Sendable (QSOffer) -> Void,
                progress: @escaping @Sendable (Int64) -> Void, fileDone: @escaping @Sendable (URL) -> Void,
                text: @escaping @Sendable (QSTextMeta, String) -> Void, end: @escaping @Sendable (QSEnd) -> Void) {
        self.send = send; self.offer = offer; self.progress = progress
        self.fileDone = fileDone; self.text = text; self.end = end
    }
}

public final class QSSession: @unchecked Sendable {
    enum State: Equatable {
        case connectionRequest, clientInit, clientFinish, connectionResponse
        case pairedKey, pairedResult, introduction, awaitingUser, receiving, finished
    }

    /// Kayit / yarim dosya adlari icin oturum kimligi.
    public let sessionId: String
    public private(set) var pin: String?
    public private(set) var senderName = "Android"
    var state: State = .connectionRequest

    private let cb: QSSessionCallbacks
    private let ukey2: QSUkey2Server
    private var d2d: QSD2DContext?
    private var buffer = QSFrameBuffer()
    private var keepAliveSeq: UInt32 = 0

    private var bytesPayloads: [Int64: Data] = [:]
    /// `bytesPayloads` icindeki toplam bayt (oturum basina tavan: maxBufferedBytes).
    private var bufferedBytes = 0
    /// Kullanici kabul ettikten sonra bildirilen (meta) toplam; alinan bayt bunu asarsa oturum kapanir.
    private var declaredTotal: Int64 = 0
    private var completedFiles: Set<Int64> = []
    private var files: [Int64: (fid: Int, meta: QSFileMeta)] = [:]
    private var texts: [Int64: QSTextMeta] = [:]
    private var writers: [Int64: AktarDosyaYazici] = [:]
    private var pending: Set<Int64> = []
    private var received: Int64 = 0
    /// Ilerleme bildirimi en cok 100 ms'de bir (her parca icin ana is parcacigina is gondermemek icin); dosya sonunda her zaman.
    private var lastProgress: UInt64 = 0
    private func reportProgress(force: Bool) {
        let now = DispatchTime.now().uptimeNanoseconds
        guard force || now &- lastProgress >= 100_000_000 else { return }
        lastProgress = now
        cb.progress(received)
    }
    private var destination: URL?

    static let maxBytesPayload = 16 * 1024 * 1024
    /// Oturum basina tum BYTES tamponlarinin toplami ve eszamanli BYTES payload sayisi (bellek DoS korumasi).
    static let maxBufferedBytes = 32 * 1024 * 1024
    static let maxConcurrentBytesPayloads = 8
    /// Tek tanitimda en cok oge (dosya + metin).
    static let maxIntroItems = 1000

    public init(sessionId: String, ukey2: QSUkey2Server = QSUkey2Server(), callbacks: QSSessionCallbacks) {
        self.sessionId = sessionId
        self.ukey2 = ukey2
        self.cb = callbacks
    }

    public var isFinished: Bool { state == .finished }
    public var isEncrypted: Bool { d2d != nil }

    // MARK: Giris

    /// Soketten gelen ham baytlar.
    public func receive(_ data: Data) {
        guard state != .finished else { return }
        buffer.append(data)
        do {
            while state != .finished, let frame = try buffer.next() { try handle(frame) }
        } catch QSCryptoError.alert(let alert) {
            cb.send(QSFrameBuffer.frame(alert))
            fail(String(localized: "UKEY2 reddedildi"))
        } catch {
            fail(String(localized: "Protokol hatası"))
        }
    }

    /// Soket kapandi.
    public func peerClosed() {
        guard state != .finished else { return }
        if state == .receiving && pending.isEmpty { finish(.done); return }
        fail(state == .receiving ? String(localized: "Bağlantı koptu") : String(localized: "Gönderen vazgeçti"))
    }

    /// El sikisma (UKEY2 + baglanti yaniti) suresi doldu: sifreli kanal kurulmadiysa oturum kapanir.
    public func handshakeTimedOut() {
        guard state != .finished, d2d == nil else { return }
        fail(String(localized: "El sıkışma zaman aşımı"))
    }

    /// Keep-alive (sifreli asamada); sunucu zamanlayicisi cagirir.
    public func tick() {
        guard state != .finished, d2d != nil else { return }
        keepAliveSeq &+= 1
        sendOffline(QSOfflineFrame.keepAlive(ack: false, seq: keepAliveSeq))
    }

    /// Kullanici karari. `destination`: kayit klasoru (kabulde).
    public func decide(accept: Bool, destination: URL?, status: Int? = nil) {
        guard state == .awaitingUser else { return }
        guard accept, let destination else {
            sendShare(QSShareFrame.response(status: status ?? QSShareStatus.reject))
            sendOffline(QSOfflineFrame.disconnection())
            finish(.rejected)
            return
        }
        self.destination = destination
        state = .receiving
        sendShare(QSShareFrame.response(status: QSShareStatus.accept))
        if pending.isEmpty { finish(.done) }
    }

    /// Kullanici aktarimi iptal etti.
    public func cancelByUser() {
        guard state != .finished else { return }
        if d2d != nil { sendShare(QSShareFrame.cancel()); sendOffline(QSOfflineFrame.disconnection()) }
        fail(String(localized: "İptal edildi"))
    }

    // MARK: Cerceveler

    private func handle(_ frame: Data) throws {
        switch state {
        case .connectionRequest:
            guard case .connectionRequest(_, let info, _) = try QSOfflineFrame.parse(frame) else {
                throw QSCryptoError.badMessage("ConnectionRequest bekleniyordu")
            }
            if let info, let n = QSAdvert.deviceName(fromEndpointInfo: info) { senderName = n }
            state = .clientInit
        case .clientInit:
            let serverInit = try ukey2.handleClientInit(frame)
            cb.send(QSFrameBuffer.frame(serverInit))
            state = .clientFinish
        case .clientFinish:
            let r = try ukey2.handleClientFinish(frame)
            pin = QSPin.fourDigits(r.authString)
            d2dPending = QSD2DContext(encodeKey: r.encodeKey, decodeKey: r.decodeKey)
            // Baglanti katmaninda hemen kabul (Nearby Sharing gelen baglantiyi otomatik kabul eder).
            cb.send(QSFrameBuffer.frame(QSOfflineFrame.connectionResponseAccept()))
            state = .connectionResponse
        case .connectionResponse:
            guard case .connectionResponse(let accept) = try QSOfflineFrame.parse(frame) else {
                throw QSCryptoError.badMessage("ConnectionResponse bekleniyordu")
            }
            guard accept else { finish(.cancelledByPeer); return }
            d2d = d2dPending
            d2dPending = nil
            state = .pairedKey
            // Sertifika yok: rastgele imza (72) + rastgele secret_id_hash (6), kaynaktaki yedek davranis.
            sendShare(QSShareFrame.pairedKeyEncryption(signedData: QSRandom.bytes(72), secretIdHash: QSRandom.bytes(6)))
        default:
            try handleEncrypted(frame)
        }
    }

    private var d2dPending: QSD2DContext?

    private func handleEncrypted(_ raw: Data) throws {
        guard let d2d else { throw QSCryptoError.crypto }
        let plain: Data
        do {
            plain = try d2d.decode(raw)
        } catch {
            // base_endpoint_channel.cc: cozulemeyen ama duz KEEP_ALIVE / DISCONNECTION olan cerceve kabul edilir.
            switch try? QSOfflineFrame.parse(raw) {
            case .keepAlive?: return
            case .disconnection?: peerClosed(); return
            default: throw error
            }
        }
        switch try QSOfflineFrame.parse(plain) {
        case .keepAlive(let ack, let seq):
            if !ack { sendOffline(QSOfflineFrame.keepAlive(ack: true, seq: seq)) }
        case .disconnection:
            peerClosed()
        case .payload(let type, let header, let chunk, let control):
            if type == 2, control == 2 || control == 1 {   // CONTROL: PAYLOAD_CANCELED / PAYLOAD_ERROR
                if files[header.id] != nil || texts[header.id] != nil { fail(String(localized: "Gönderen aktarımı durdurdu")) }
                return
            }
            guard type == 1, let chunk else { return }
            try handleChunk(header, chunk)
        default:
            break   // BANDWIDTH_UPGRADE_NEGOTIATION vb.: Wi-Fi LAN'da gerekmez, yok sayilir
        }
    }

    private func handleChunk(_ header: QSPayloadHeader, _ chunk: QSPayloadChunk) throws {
        if let f = files[header.id] {
            // Onaydan once dosya payload'i kabul edilmez; boyut onaylanan meta ile ayni olmali.
            guard state == .receiving, let destination else { throw QSCryptoError.badMessage("onaysiz dosya") }
            guard !completedFiles.contains(header.id), header.totalSize == f.meta.size, f.meta.size >= 0,
                  chunk.offset >= 0 else { throw QSCryptoError.badMessage("dosya boyutu") }
            let (end, o1) = chunk.offset.addingReportingOverflow(Int64(chunk.body.count))
            let (sum, o2) = received.addingReportingOverflow(Int64(chunk.body.count))
            guard !o1, !o2, end <= f.meta.size, sum <= declaredTotal else { throw QSCryptoError.badMessage("boyut asimi") }
            let w: AktarDosyaYazici
            if let existing = writers[header.id] {
                w = existing
            } else {
                let part = destination.appendingPathComponent(AktarAd.partAdi(aid: sessionId, fid: f.fid, ad: f.meta.name))
                try? FileManager.default.removeItem(at: part)
                w = try AktarDosyaYazici(partURL: part, ad: f.meta.name, boyut: f.meta.size, degisme: nil, fid: f.fid, devamEt: 0)
                writers[header.id] = w
            }
            if !chunk.body.isEmpty {
                do { try w.yaz(ofset: UInt64(chunk.offset), bayt: chunk.body) } catch {
                    fail(String(localized: "Dosya yazılamadı")); return
                }
                received = sum
                reportProgress(force: chunk.isLast)
            }
            if chunk.isLast {
                if chunk.body.isEmpty { reportProgress(force: true) }
                writers[header.id] = nil
                completedFiles.insert(header.id)
                switch try w.bitir(sha256: w.sha256, hedefKlasor: destination) {
                case .tamam(let url): cb.fileDone(url)
                default: fail(String(localized: "Dosya eksik geldi")); return
                }
                pending.remove(header.id)
                if pending.isEmpty { finish(.done) }
            }
            return
        }
        // Tanitimda olmayan FILE / STREAM payload'i kabul edilmez.
        guard header.type == QSPayloadHeader.Kind.bytes.rawValue else { throw QSCryptoError.badMessage("beklenmeyen payload turu") }
        if texts[header.id] != nil { guard state == .receiving else { throw QSCryptoError.badMessage("onaysiz metin") } }
        // BYTES: Sharing cercevesi ya da metin
        let before = bytesPayloads[header.id]?.count ?? 0
        if bytesPayloads[header.id] == nil, bytesPayloads.count >= Self.maxConcurrentBytesPayloads {
            throw QSCryptoError.badMessage("cok payload")
        }
        guard header.totalSize <= Int64(Self.maxBytesPayload) else { throw QSCryptoError.badMessage("buyuk payload") }
        var buf = bytesPayloads[header.id] ?? Data()
        guard chunk.offset == Int64(buf.count) else { throw QSCryptoError.badMessage("ofset") }
        buf.append(chunk.body)
        guard buf.count <= Self.maxBytesPayload, bufferedBytes - before + buf.count <= Self.maxBufferedBytes else {
            throw QSCryptoError.badMessage("buyuk payload")
        }
        guard chunk.isLast else { bytesPayloads[header.id] = buf; bufferedBytes += buf.count - before; return }
        bytesPayloads[header.id] = nil
        bufferedBytes -= before
        if let t = texts[header.id] {
            guard state == .receiving else { return }
            received += Int64(buf.count)
            reportProgress(force: true)
            cb.text(t, String(decoding: buf, as: UTF8.self))
            pending.remove(header.id)
            if pending.isEmpty { finish(.done) }
            return
        }
        try handleShare(QSShareFrame.parse(buf))
    }

    private func handleShare(_ f: QSShareFrame) throws {
        switch f {
        case .cancel:
            finish(.cancelledByPeer)
        case .pairedKeyEncryption where state == .pairedKey:
            // Karsi tarafin sertifikasini dogrulayamayiz: UNABLE (kaynakta "Herkes" gorunurlugunde kabul edilir).
            sendShare(QSShareFrame.pairedKeyResult(status: 3))
            state = .pairedResult
        case .pairedKeyResult where state == .pairedResult:
            state = .introduction
        case .introduction(let fs, let ts, _) where state == .introduction:
            guard !fs.isEmpty || !ts.isEmpty else {
                sendShare(QSShareFrame.response(status: QSShareStatus.unsupported))
                sendOffline(QSOfflineFrame.disconnection())
                finish(.failed(String(localized: "Desteklenmeyen paylaşım türü")))
                return
            }
            // Sinir ve tasma denetimi: negatif boyut, tekrarlayan payload kimligi, asiri oge sayisi, toplam tasmasi.
            let ids = fs.map(\.payloadId) + ts.map(\.payloadId)
            let offer = QSOffer(senderName: senderName, pin: pin ?? "----", files: fs, texts: ts)
            guard fs.count + ts.count <= Self.maxIntroItems, Set(ids).count == ids.count,
                  !fs.contains(where: { $0.size < 0 }), !ts.contains(where: { $0.size < 0 }),
                  offer.total < Int64.max else {
                sendShare(QSShareFrame.response(status: QSShareStatus.unsupported))
                sendOffline(QSOfflineFrame.disconnection())
                finish(.failed(String(localized: "Protokol hatası")))
                return
            }
            declaredTotal = offer.total
            for (i, m) in fs.enumerated() { files[m.payloadId] = (i, m); pending.insert(m.payloadId) }
            for t in ts { texts[t.payloadId] = t; pending.insert(t.payloadId) }
            state = .awaitingUser
            cb.offer(offer)
        default:
            break
        }
    }

    // MARK: Cikis

    private func sendOffline(_ frame: Data) {
        guard let d2d, let enc = try? d2d.encode(frame) else { return }
        cb.send(QSFrameBuffer.frame(enc))
    }

    /// Sharing cercevesini BYTES payload olarak yollar: veri parcasi + bos LAST_CHUNK (outgoing_payload_manager.cc).
    private func sendShare(_ frame: Data) {
        let id = Int64.random(in: 1...Int64.max)
        let header = QSPayloadHeader(id: id, type: QSPayloadHeader.Kind.bytes.rawValue, totalSize: Int64(frame.count))
        sendOffline(QSOfflineFrame.payloadData(header, QSPayloadChunk(flags: 0, offset: 0, body: frame)))
        sendOffline(QSOfflineFrame.payloadData(header, QSPayloadChunk(flags: QSPayloadChunk.lastChunk,
                                                                     offset: Int64(frame.count), body: Data())))
    }

    private func fail(_ why: String) { finish(.failed(why)) }

    private func finish(_ end: QSEnd) {
        guard state != .finished else { return }
        state = .finished
        for w in writers.values { w.kapat(sil: true) }
        writers = [:]
        bytesPayloads = [:]; bufferedBytes = 0
        cb.end(end)
    }
}

/// IP basina tek el sikisma (QuickShareServer): ayni adresten, onceki baglanti sifreli kanali kurmadan yenisi kabul edilmez.
public enum QSElSikismaKapisi {
    public static func izinli(ip: String, elSikismadakiler: [String]) -> Bool {
        !elSikismadakiler.contains(ip)
    }
}
