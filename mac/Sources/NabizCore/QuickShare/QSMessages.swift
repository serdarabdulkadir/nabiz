import Foundation

// Quick Share mesajlari: yalniz alicinin kullandigi alanlar. Alan numaralari:
// - ukey.proto, securemessage.proto, securegcm.proto, device_to_device_messages.proto (google/ukey2, Apache-2.0)
// - offline_wire_formats.proto (google/nearby connections, Apache-2.0)
// - wire_format.proto (google/nearby sharing, Apache-2.0)
// Kopyalari QuickShare/proto/ altinda (derlemeye girmez).

// MARK: UKEY2 (package securegcm)

public enum QSUkey2Type: Int {
    case alert = 1, clientInit = 2, serverInit = 3, clientFinish = 4
}

/// Ukey2HandshakeCipher.P256_SHA512
public let qsCipherP256Sha512 = 100
/// UKey2Handshake kNextProtocol
public let qsNextProtocol = "AES_256_CBC-HMAC_SHA256"

public struct QSUkey2Message {
    public var type: Int
    public var data: Data

    public init(type: Int, data: Data) { self.type = type; self.data = data }

    public static func parse(_ d: Data) throws -> QSUkey2Message {
        let f = try QSReader.fields(d)
        return QSUkey2Message(type: f.last(1)?.int ?? 0, data: f.last(2)?.bytes ?? Data())
    }

    public func encoded() -> Data {
        var w = QSWriter()
        w.int(1, Int64(type))
        w.bytes(2, data)
        return w.data
    }
}

public struct QSClientInit {
    public var version: Int?
    public var random: Data?
    public var commitments: [(cipher: Int, commitment: Data)] = []
    public var nextProtocol: String?

    public init() {}

    public static func parse(_ d: Data) throws -> QSClientInit {
        let f = try QSReader.fields(d)
        var c = QSClientInit()
        c.version = f.last(1)?.int
        c.random = f.last(2)?.bytes
        for cc in f.all(3) {
            let s = try QSReader.fields(cc.bytes)
            guard let ci = s.last(1)?.int, let cm = s.last(2)?.bytes else { continue }
            c.commitments.append((ci, cm))
        }
        c.nextProtocol = f.last(4)?.string
        return c
    }

    public func encoded() -> Data {
        var w = QSWriter()
        if let version { w.int(1, Int64(version)) }
        if let random { w.bytes(2, random) }
        for c in commitments {
            var s = QSWriter()
            s.int(1, Int64(c.cipher))
            s.bytes(2, c.commitment)
            w.bytes(3, s.data)
        }
        if let nextProtocol { w.string(4, nextProtocol) }
        return w.data
    }
}

public struct QSServerInit {
    public var version: Int
    public var random: Data
    public var cipher: Int
    public var publicKey: Data   // serilestirilmis GenericPublicKey

    public func encoded() -> Data {
        var w = QSWriter()
        w.int(1, Int64(version))
        w.bytes(2, random)
        w.int(3, Int64(cipher))
        w.bytes(4, publicKey)
        return w.data
    }

    public static func parse(_ d: Data) throws -> QSServerInit {
        let f = try QSReader.fields(d)
        return QSServerInit(version: f.last(1)?.int ?? 0, random: f.last(2)?.bytes ?? Data(),
                            cipher: f.last(3)?.int ?? 0, publicKey: f.last(4)?.bytes ?? Data())
    }
}

/// Ukey2Alert.AlertType (yalniz gonderdiklerimiz).
public enum QSUkey2Alert: Int {
    case badMessage = 1, badMessageType = 2, incorrectMessage = 3, badMessageData = 4
    case badVersion = 100, badRandom = 101, badHandshakeCipher = 102, badNextProtocol = 103, badPublicKey = 104
    case internalError = 200

    public func message(_ text: String) -> Data {
        var a = QSWriter()
        a.int(1, Int64(rawValue))
        a.string(2, text)
        return QSUkey2Message(type: QSUkey2Type.alert.rawValue, data: a.data).encoded()
    }
}

// MARK: securemessage

/// GenericPublicKey { type = EC_P256(1); ec_p256_public_key { x, y } } — koordinatlar buyuk sonlu ikiye tumleyen.
public enum QSGenericPublicKey {
    public static func encode(x: Data, y: Data) -> Data {
        var ec = QSWriter()
        ec.bytes(1, x)
        ec.bytes(2, y)
        var w = QSWriter()
        w.int(1, 1)
        w.bytes(2, ec.data)
        return w.data
    }

    /// (x, y) ya da nil (tur EC_P256 degil / eksik).
    public static func decode(_ d: Data) throws -> (x: Data, y: Data)? {
        let f = try QSReader.fields(d)
        guard f.last(1)?.int == 1, let ec = f.last(2)?.bytes else { return nil }
        let e = try QSReader.fields(ec)
        guard let x = e.last(1)?.bytes, let y = e.last(2)?.bytes else { return nil }
        return (x, y)
    }
}

public struct QSHeader {
    public var signatureScheme: Int      // SigScheme: HMAC_SHA256 = 1
    public var encryptionScheme: Int     // EncScheme: NONE = 1, AES_256_CBC = 2
    public var verificationKeyId: Data?
    public var decryptionKeyId: Data?
    public var iv: Data?
    public var publicMetadata: Data?
    public var associatedDataLength: Int = 0

    public init(signatureScheme: Int, encryptionScheme: Int, iv: Data?, publicMetadata: Data?) {
        self.signatureScheme = signatureScheme
        self.encryptionScheme = encryptionScheme
        self.iv = iv
        self.publicMetadata = publicMetadata
    }

    public func encoded() -> Data {
        var w = QSWriter()
        w.int(1, Int64(signatureScheme))
        w.int(2, Int64(encryptionScheme))
        if let verificationKeyId { w.bytes(3, verificationKeyId) }
        if let decryptionKeyId { w.bytes(4, decryptionKeyId) }
        if let iv { w.bytes(5, iv) }
        if let publicMetadata { w.bytes(6, publicMetadata) }
        if associatedDataLength > 0 { w.uint(7, UInt64(associatedDataLength)) }
        return w.data
    }

    public static func parse(_ d: Data) throws -> QSHeader? {
        let f = try QSReader.fields(d)
        guard let s = f.last(1)?.int, let e = f.last(2)?.int else { return nil }
        var h = QSHeader(signatureScheme: s, encryptionScheme: e, iv: f.last(5)?.bytes, publicMetadata: f.last(6)?.bytes)
        h.verificationKeyId = f.last(3)?.bytes
        h.decryptionKeyId = f.last(4)?.bytes
        h.associatedDataLength = f.last(7)?.int ?? 0
        return h
    }
}

// MARK: Nearby Connections (package location.nearby.connections)

public enum QSV1Type: Int {
    case connectionRequest = 1, connectionResponse = 2, payloadTransfer = 3, bandwidthUpgrade = 4
    case keepAlive = 5, disconnection = 6
}

public struct QSConnectionRequest {
    public var endpointId: String = ""
    public var endpointName: String = ""
    public var endpointInfo: Data?
    public var keepAliveIntervalMillis: Int = 0
    public var keepAliveTimeoutMillis: Int = 0

    public init() {}

    static func parse(_ d: Data) throws -> QSConnectionRequest {
        let f = try QSReader.fields(d)
        var r = QSConnectionRequest()
        r.endpointId = f.last(1)?.string ?? ""
        r.endpointName = f.last(2)?.string ?? ""
        r.endpointInfo = f.last(6)?.bytes
        r.keepAliveIntervalMillis = f.last(8)?.int ?? 0
        r.keepAliveTimeoutMillis = f.last(9)?.int ?? 0
        return r
    }

    func encoded() -> Data {
        var w = QSWriter()
        w.string(1, endpointId)
        if !endpointName.isEmpty { w.string(2, endpointName) }
        if let endpointInfo { w.bytes(6, endpointInfo) }
        if keepAliveIntervalMillis > 0 { w.int(8, Int64(keepAliveIntervalMillis)) }
        if keepAliveTimeoutMillis > 0 { w.int(9, Int64(keepAliveTimeoutMillis)) }
        return w.data
    }
}

public struct QSPayloadHeader: Equatable {
    public enum Kind: Int { case unknown = 0, bytes = 1, file = 2, stream = 3 }
    public var id: Int64
    public var type: Int
    public var totalSize: Int64
    public var fileName: String?

    public init(id: Int64, type: Int, totalSize: Int64, fileName: String? = nil) {
        self.id = id; self.type = type; self.totalSize = totalSize; self.fileName = fileName
    }

    func encoded() -> Data {
        var w = QSWriter()
        w.int(1, id)
        w.int(2, Int64(type))
        w.int(3, totalSize)
        if let fileName { w.string(5, fileName) }
        return w.data
    }

    static func parse(_ d: Data) throws -> QSPayloadHeader {
        let f = try QSReader.fields(d)
        return QSPayloadHeader(id: f.last(1)?.int64 ?? 0, type: f.last(2)?.int ?? 0,
                               totalSize: f.last(3)?.int64 ?? 0, fileName: f.last(5)?.string)
    }
}

public struct QSPayloadChunk: Equatable {
    public static let lastChunk = 1
    public var flags: Int
    public var offset: Int64
    public var body: Data

    public init(flags: Int, offset: Int64, body: Data) { self.flags = flags; self.offset = offset; self.body = body }
    public var isLast: Bool { flags & Self.lastChunk != 0 }

    func encoded() -> Data {
        var w = QSWriter()
        w.int(1, Int64(flags))
        w.int(2, offset)
        if !body.isEmpty { w.bytes(3, body) }
        return w.data
    }

    static func parse(_ d: Data) throws -> QSPayloadChunk {
        let f = try QSReader.fields(d)
        return QSPayloadChunk(flags: f.last(1)?.int ?? 0, offset: f.last(2)?.int64 ?? 0, body: f.last(3)?.bytes ?? Data())
    }
}

/// OfflineFrame { version = V1; v1 { type, ... } } — yalniz alicinin gordugu / gonderdigi alt cerceveler.
public enum QSOfflineFrame: Equatable {
    case connectionRequest(endpointId: String, endpointInfo: Data?, keepAliveIntervalMillis: Int)
    /// `accept`: response == ACCEPT ya da (eski) status == 0.
    case connectionResponse(accept: Bool)
    /// packet_type: DATA = 1, CONTROL = 2, PAYLOAD_ACK = 3
    case payload(packetType: Int, header: QSPayloadHeader, chunk: QSPayloadChunk?, controlEvent: Int?)
    case keepAlive(ack: Bool, seq: UInt32)
    case disconnection
    case other(type: Int)

    public static func parse(_ d: Data) throws -> QSOfflineFrame {
        let f = try QSReader.fields(d)
        guard f.last(1)?.int == 1, let v1b = f.last(2)?.bytes else { return .other(type: 0) }
        let v1 = try QSReader.fields(v1b)
        let type = v1.last(1)?.int ?? 0
        switch type {
        case QSV1Type.connectionRequest.rawValue:
            let r = try QSConnectionRequest.parse(v1.last(2)?.bytes ?? Data())
            let info = r.endpointInfo ?? (r.endpointName.isEmpty ? nil : Data(r.endpointName.utf8))
            return .connectionRequest(endpointId: r.endpointId, endpointInfo: info,
                                      keepAliveIntervalMillis: r.keepAliveIntervalMillis)
        case QSV1Type.connectionResponse.rawValue:
            let s = try QSReader.fields(v1.last(3)?.bytes ?? Data())
            if let resp = s.last(3)?.int { return .connectionResponse(accept: resp == 1) }
            return .connectionResponse(accept: (s.last(1)?.int ?? -1) == 0)
        case QSV1Type.payloadTransfer.rawValue:
            let p = try QSReader.fields(v1.last(4)?.bytes ?? Data())
            let header = try QSPayloadHeader.parse(p.last(2)?.bytes ?? Data())
            let chunk = try p.last(3).map { try QSPayloadChunk.parse($0.bytes) }
            let control = try p.last(4).map { try QSReader.fields($0.bytes).last(1)?.int ?? 0 }
            return .payload(packetType: p.last(1)?.int ?? 0, header: header, chunk: chunk, controlEvent: control)
        case QSV1Type.keepAlive.rawValue:
            let k = try QSReader.fields(v1.last(6)?.bytes ?? Data())
            return .keepAlive(ack: k.last(1)?.bool ?? false, seq: UInt32(truncatingIfNeeded: k.last(2)?.varint ?? 0))
        case QSV1Type.disconnection.rawValue:
            return .disconnection
        default:
            return .other(type: type)
        }
    }

    private static func wrap(_ type: QSV1Type, field: Int, _ sub: Data) -> Data {
        var v1 = QSWriter()
        v1.int(1, Int64(type.rawValue))
        v1.bytes(field, sub)
        var w = QSWriter()
        w.int(1, 1)
        w.bytes(2, v1.data)
        return w.data
    }

    /// offline_frames.cc ForConnectionResponse(kSuccess): status (eski, 0 = OK) + response ACCEPT + os_info.
    /// Baglanti katmaninda hep kabul edilir; paylasimin reddi Sharing katmanindaki yanitla yapilir.
    public static func connectionResponseAccept(osType: Int = 4) -> Data {
        var os = QSWriter()
        os.int(1, Int64(osType))   // OsInfo.OsType.APPLE = 4
        var s = QSWriter()
        s.int(1, 0)
        s.int(3, 1)
        s.bytes(4, os.data)
        s.int(5, 0)
        return wrap(.connectionResponse, field: 3, s.data)
    }

    /// Test ve gonderici benzetimi icin.
    public static func connectionRequest(endpointId: String, endpointInfo: Data) -> Data {
        var r = QSConnectionRequest()
        r.endpointId = endpointId
        r.endpointInfo = endpointInfo
        return wrap(.connectionRequest, field: 2, r.encoded())
    }

    /// ForDataPayloadTransfer.
    public static func payloadData(_ header: QSPayloadHeader, _ chunk: QSPayloadChunk) -> Data {
        var p = QSWriter()
        p.int(1, 1)
        p.bytes(2, header.encoded())
        p.bytes(3, chunk.encoded())
        return wrap(.payloadTransfer, field: 4, p.data)
    }

    /// ForKeepAlive(ack, seq_num).
    public static func keepAlive(ack: Bool, seq: UInt32) -> Data {
        var k = QSWriter()
        k.bool(1, ack)
        k.uint(2, UInt64(seq))
        return wrap(.keepAlive, field: 6, k.data)
    }

    /// ForDisconnection(false, false).
    public static func disconnection() -> Data {
        var d = QSWriter()
        d.bool(1, false)
        d.bool(2, false)
        return wrap(.disconnection, field: 7, d.data)
    }
}

// MARK: Nearby Sharing (package nearby.sharing.service.proto)

public struct QSFileMeta: Equatable, Sendable {
    public var name: String
    public var payloadId: Int64
    public var size: Int64
    public var mimeType: String
    public init(name: String, payloadId: Int64, size: Int64, mimeType: String) {
        self.name = name; self.payloadId = payloadId; self.size = size; self.mimeType = mimeType
    }
}

public struct QSTextMeta: Equatable, Sendable {
    /// TextMetadata.Type: TEXT = 1, URL = 2, ADDRESS = 3, PHONE_NUMBER = 4
    public var kind: Int
    public var title: String
    public var payloadId: Int64
    public var size: Int64
    public init(kind: Int, title: String, payloadId: Int64, size: Int64) {
        self.kind = kind; self.title = title; self.payloadId = payloadId; self.size = size
    }
    public var isURL: Bool { kind == 2 }
}

public enum QSShareFrame: Equatable {
    case introduction(files: [QSFileMeta], texts: [QSTextMeta], unsupported: Int)
    case response(status: Int)
    case pairedKeyEncryption
    case pairedKeyResult(status: Int)
    case cancel
    case other(type: Int)

    public static func parse(_ d: Data) throws -> QSShareFrame {
        let f = try QSReader.fields(d)
        guard f.last(1)?.int == 1, let v1b = f.last(2)?.bytes else { return .other(type: 0) }
        let v1 = try QSReader.fields(v1b)
        let type = v1.last(1)?.int ?? 0
        switch type {
        case 1:
            let intro = try QSReader.fields(v1.last(2)?.bytes ?? Data())
            var files: [QSFileMeta] = []
            for fm in intro.all(1) {
                let m = try QSReader.fields(fm.bytes)
                files.append(QSFileMeta(name: m.last(1)?.string ?? "", payloadId: m.last(3)?.int64 ?? 0,
                                        size: m.last(4)?.int64 ?? 0,
                                        mimeType: m.last(5)?.string ?? "application/octet-stream"))
            }
            var texts: [QSTextMeta] = []
            for tm in intro.all(2) {
                let m = try QSReader.fields(tm.bytes)
                texts.append(QSTextMeta(kind: m.last(3)?.int ?? 0, title: m.last(2)?.string ?? "",
                                        payloadId: m.last(4)?.int64 ?? 0, size: m.last(5)?.int64 ?? 0))
            }
            // wifi_credentials_metadata = 4, app_metadata = 5, stream_metadata = 7: desteklenmez
            let unsupported = intro.all(4).count + intro.all(5).count + intro.all(7).count
            return .introduction(files: files, texts: texts, unsupported: unsupported)
        case 2:
            let r = try QSReader.fields(v1.last(3)?.bytes ?? Data())
            return .response(status: r.last(1)?.int ?? 0)
        case 3: return .pairedKeyEncryption
        case 4:
            let r = try QSReader.fields(v1.last(5)?.bytes ?? Data())
            return .pairedKeyResult(status: r.last(1)?.int ?? 0)
        case 6: return .cancel
        default: return .other(type: type)
        }
    }

    private static func wrap(type: Int, field: Int, _ sub: Data?) -> Data {
        var v1 = QSWriter()
        v1.int(1, Int64(type))
        if let sub { v1.bytes(field, sub) }
        var w = QSWriter()
        w.int(1, 1)
        w.bytes(2, v1.data)
        return w.data
    }

    /// PairedKeyEncryptionFrame: sertifikamiz yok; kaynak da bu durumda rastgele imza (72 bayt) ve
    /// rastgele secret_id_hash (6 bayt) yollar (paired_key_verification_runner.cc).
    public static func pairedKeyEncryption(signedData: Data, secretIdHash: Data) -> Data {
        var p = QSWriter()
        p.bytes(1, signedData)
        p.bytes(2, secretIdHash)
        return wrap(type: 3, field: 4, p.data)
    }

    /// PairedKeyResultFrame { status, os_type } — UNABLE = 3, OSType.MACOS = 5.
    public static func pairedKeyResult(status: Int, osType: Int = 5) -> Data {
        var p = QSWriter()
        p.int(1, Int64(status))
        p.int(2, Int64(osType))
        return wrap(type: 4, field: 5, p.data)
    }

    /// ConnectionResponseFrame.Status: ACCEPT = 1, REJECT = 2, NOT_ENOUGH_SPACE = 3, UNSUPPORTED_ATTACHMENT_TYPE = 4, TIMED_OUT = 5
    public static func response(status: Int) -> Data {
        var p = QSWriter()
        p.int(1, Int64(status))
        return wrap(type: 2, field: 3, p.data)
    }

    public static func cancel() -> Data { wrap(type: 6, field: 0, nil) }

    /// Test icin: tanitim cercevesi.
    public static func introduction(files: [QSFileMeta], texts: [QSTextMeta]) -> Data {
        var intro = QSWriter()
        for f in files {
            var m = QSWriter()
            m.string(1, f.name)
            m.int(3, f.payloadId)
            m.int(4, f.size)
            m.string(5, f.mimeType)
            intro.bytes(1, m.data)
        }
        for t in texts {
            var m = QSWriter()
            m.string(2, t.title)
            m.int(3, Int64(t.kind))
            m.int(4, t.payloadId)
            m.int(5, t.size)
            intro.bytes(2, m.data)
        }
        return wrap(type: 1, field: 2, intro.data)
    }
}

public enum QSShareStatus {
    public static let accept = 1, reject = 2, notEnoughSpace = 3, unsupported = 4, timedOut = 5
}
