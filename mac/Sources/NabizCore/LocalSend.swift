import Foundation
import CryptoKit

// LocalSend protokol v2 modelleri (docs/protokol.md bolum 15). Ag yok; JSON, cihaz listesi, parmak izi, chunked cozucu.
// Alan adlari Android `localsend/LsModel.kt` ile aynidir.

public enum LsConst {
    public static let port = 53317
    public static let group = "224.0.0.167"
    public static let api = "/api/localsend/v2"
    public static let ttl: TimeInterval = 60
}

public enum LsError: Error, Equatable, Sendable { case bozuk(String) }

/// Cihaz bilgisi (duyuru, /register, /info ve prepare-upload `info`).
public struct LsInfo: Equatable, Sendable {
    public var alias: String
    public var fingerprint: String
    public var version: String
    public var deviceModel: String?
    public var deviceType: String?
    public var port: Int
    public var `protocol`: String
    public var download: Bool
    /// Nabiz cihazId'si (bilinmeyen ek alan; resmi LocalSend yok sayar). Nabiz oturumundaki es ile cift gorunmeyi onler.
    public var nabizId: String?

    public init(alias: String, fingerprint: String, version: String = "2.0", deviceModel: String? = nil,
                deviceType: String? = nil, port: Int = LsConst.port, protocol proto: String = "http", download: Bool = false, nabizId: String? = nil) {
        self.alias = alias; self.fingerprint = fingerprint; self.version = version
        self.deviceModel = deviceModel; self.deviceType = deviceType
        self.port = port; self.protocol = proto; self.download = download; self.nabizId = nabizId
    }
}

/// Listedeki cihaz: bilgi + adres + son gorulme.
public struct LsDevice: Equatable, Sendable, Identifiable {
    public var info: LsInfo
    public var ip: String
    public var lastSeen: Date
    public var id: String { info.fingerprint }
    public var alias: String { info.alias }
    public init(info: LsInfo, ip: String, lastSeen: Date) { self.info = info; self.ip = ip; self.lastSeen = lastSeen }
}

/// Aktif Nabiz oturumundaki es: cihazId, IP, ad.
public struct LsPeer: Equatable, Sendable {
    public var id: String?
    public var ip: String?
    public var alias: String?
    public init(id: String?, ip: String?, alias: String?) { self.id = id; self.ip = ip; self.alias = alias }
}

public enum LsVisible {
    /// Aktif Nabiz oturumundaki esin LocalSend girdisini gizler (cift avatar). `peer == nil` (oturum yok): hepsi gorunur.
    /// Eslesme: nabizId == es cihazId; nabizId yoksa IP ve ad ayni.
    public static func filter(_ devices: [LsDevice], peer: LsPeer?, normalize: (String) -> String = { $0 }) -> [LsDevice] {
        guard let peer else { return devices }
        return devices.filter { d in
            if let nid = d.info.nabizId { return !(peer.id != nil && nid == peer.id) }
            if let pip = peer.ip, let pa = peer.alias { return !(normalize(d.ip) == normalize(pip) && d.alias == pa) }
            return true
        }
    }
}

public enum LsJSON {
    private static func object(_ data: Data) throws -> [String: Any] {
        guard let o = try? JSONSerialization.jsonObject(with: data), let m = o as? [String: Any] else {
            throw LsError.bozuk("nesne degil")
        }
        return m
    }

    private static func encode(_ o: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }

    /// `announce`: yalniz coklu yayinda yazilir (nil: hic yazilmaz).
    public static func infoMap(_ i: LsInfo, announce: Bool? = nil) -> [String: Any] {
        var m: [String: Any] = ["alias": i.alias, "version": i.version, "fingerprint": i.fingerprint,
                                "port": i.port, "protocol": i.protocol, "download": i.download]
        if let v = i.deviceModel { m["deviceModel"] = v }
        if let v = i.deviceType { m["deviceType"] = v }
        if let v = i.nabizId { m["nabizId"] = v }
        if let a = announce { m["announce"] = a }
        return m
    }

    public static func encodeInfo(_ i: LsInfo, announce: Bool? = nil) -> Data { encode(infoMap(i, announce: announce)) }

    static func decodeInfo(_ m: [String: Any]) throws -> LsInfo {
        guard let alias = m["alias"] as? String, let fp = m["fingerprint"] as? String, !fp.isEmpty else {
            throw LsError.bozuk("bilgi eksik")
        }
        let port = (m["port"] as? NSNumber)?.intValue.nilIf { !(1...65535).contains($0) } ?? LsConst.port
        return LsInfo(alias: String(alias.prefix(64)), fingerprint: fp, version: (m["version"] as? String) ?? "2.0",
                      deviceModel: m["deviceModel"] as? String, deviceType: m["deviceType"] as? String, port: port,
                      protocol: (m["protocol"] as? String) == "http" ? "http" : "https",
                      download: (m["download"] as? Bool) ?? false,
                      nabizId: (m["nabizId"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Ikinci deger: duyuruda `announce`.
    public static func decodeInfoText(_ data: Data) throws -> (info: LsInfo, announce: Bool?) {
        let m = try object(data)
        return (try decodeInfo(m), m["announce"] as? Bool)
    }

    public static func encodeError(_ message: String) -> Data { encode(["message": message]) }

    // MARK: prepare-upload

    public static func encodePrepareRequest(info: LsInfo, files: [LsFile]) -> Data {
        var fm: [String: Any] = [:]
        for f in files {
            var m: [String: Any] = ["id": f.id, "fileName": f.fileName, "size": f.size, "fileType": f.fileType]
            if let s = f.sha256 { m["sha256"] = s }
            if let t = f.modifiedSec { m["metadata"] = ["modified": isoString(t)] }
            fm[f.id] = m
        }
        return encode(["info": infoMap(info), "files": fm])
    }

    /// Bozuk / eksik alan: LsError (400). Dosyalar kimlige gore sirali doner (haritanin sirasi belirsiz).
    public static func decodePrepareRequest(_ data: Data) throws -> LsPrepareRequest {
        let root = try object(data)
        guard let im = root["info"] as? [String: Any], let fm = root["files"] as? [String: Any] else {
            throw LsError.bozuk("info/files yok")
        }
        let info = try decodeInfo(im)
        var files: [LsFile] = []
        for (k, v) in fm {
            guard let m = v as? [String: Any] else { throw LsError.bozuk("dosya nesne degil") }
            let id = (m["id"] as? String) ?? k
            guard let name = m["fileName"] as? String, let size = (m["size"] as? NSNumber)?.int64Value else {
                throw LsError.bozuk("dosya eksik")
            }
            guard size >= 0 else { throw LsError.bozuk("boyut negatif") }
            let type = (m["fileType"] as? String).flatMap { $0.contains("/") ? $0 : nil } ?? AktarDosya.bilinmeyenTur
            let sha = (m["sha256"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() }
            let mod = ((m["metadata"] as? [String: Any])?["modified"] as? String).flatMap(parseISO)
            files.append(LsFile(id: id, fileName: name, size: size, fileType: type, sha256: sha, modifiedSec: mod))
        }
        files.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return LsPrepareRequest(info: info, files: files)
    }

    public static func encodePrepareResponse(sessionId: String, tokens: [String: String]) -> Data {
        encode(["sessionId": sessionId, "files": tokens])
    }

    public static func decodePrepareResponse(_ data: Data) throws -> LsPrepareResponse {
        let root = try object(data)
        guard let sid = root["sessionId"] as? String, let fm = root["files"] as? [String: Any] else {
            throw LsError.bozuk("yanit eksik")
        }
        var tokens: [String: String] = [:]
        for (k, v) in fm { if let s = v as? String { tokens[k] = s } }
        return LsPrepareResponse(sessionId: sid, tokens: tokens)
    }

    // MARK: Tarih

    public static func isoString(_ epochSec: Int64) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(epochSec)))
    }

    /// ISO-8601 -> epoch sn; gecersiz ya da eski (<= 0) tarih nil.
    public static func parseISO(_ s: String?) -> Int64? {
        guard let s, !s.isEmpty else { return nil }
        let a = ISO8601DateFormatter()
        let b = ISO8601DateFormatter()
        b.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = a.date(from: s) ?? b.date(from: s) else { return nil }
        let sec = Int64(d.timeIntervalSince1970)
        return sec > 0 ? sec : nil
    }
}

private extension Int {
    func nilIf(_ bad: (Int) -> Bool) -> Int? { bad(self) ? nil : self }
}

/// prepare-upload dosya girdisi. `modifiedSec`: metadata.modified (epoch sn).
public struct LsFile: Equatable, Sendable {
    public var id: String
    public var fileName: String
    public var size: Int64
    public var fileType: String
    public var sha256: String?
    public var modifiedSec: Int64?
    public init(id: String, fileName: String, size: Int64, fileType: String = AktarDosya.bilinmeyenTur,
                sha256: String? = nil, modifiedSec: Int64? = nil) {
        self.id = id; self.fileName = fileName; self.size = size; self.fileType = fileType
        self.sha256 = sha256; self.modifiedSec = modifiedSec
    }
}

public struct LsPrepareRequest: Equatable, Sendable {
    public var info: LsInfo
    public var files: [LsFile]
}

public struct LsPrepareResponse: Equatable, Sendable {
    public var sessionId: String
    public var tokens: [String: String]
}

/// Gorulen cihazlar: 60 sn gorulmeyen duser. Kendi parmak izi eklenmez.
public struct LsDeviceList: Sendable {
    public let selfFingerprint: String
    public let ttl: TimeInterval
    private var map: [String: LsDevice] = [:]

    public init(selfFingerprint: String, ttl: TimeInterval = LsConst.ttl) { self.selfFingerprint = selfFingerprint; self.ttl = ttl }

    /// Yeni cihazsa true; kendimizse ya da yenileme ise false.
    @discardableResult
    public mutating func seen(_ info: LsInfo, ip: String, now: Date) -> Bool {
        guard !LsFingerprint.same(info.fingerprint, selfFingerprint) else { return false }
        let isNew = map[info.fingerprint] == nil
        map[info.fingerprint] = LsDevice(info: info, ip: ip, lastSeen: now)
        return isNew
    }

    /// Suresi dolanlari atar; liste degistiyse true.
    @discardableResult
    public mutating func prune(now: Date) -> Bool {
        let before = map.count
        map = map.filter { now.timeIntervalSince($0.value.lastSeen) <= ttl }
        return map.count != before
    }

    public var snapshot: [LsDevice] { map.values.sorted { $0.alias.lowercased() < $1.alias.lowercased() } }
    public mutating func clear() { map = [:] }
    public subscript(id: String) -> LsDevice? { map[id] }
}

public enum LsFingerprint {
    /// Sertifikanin DER baytlarinin SHA-256'si, kucuk harf hex.
    public static func of(der: Data) -> String { AktarHex.string(SHA256.hash(data: der)) }

    /// Kendi sertifikamizin duyurulan bicimi: buyuk harf hex (64).
    public static func certificate(der: Data) -> String { of(der: der).uppercased() }

    /// Iki duyurulan parmak izi ayni mi (buyuk / kucuk harf duyarsiz).
    public static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// Buyuk / kucuk harf ve ":" ayiracina duyarsiz karsilastirma; bos beklenen asla eslesmez.
    public static func matches(expected: String, der: Data) -> Bool {
        let e = expected.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
        return !e.isEmpty && e.lowercased() == of(der: der)
    }

    /// Kalici rastgele kimlik: 32 hex (16 bayt).
    public static func randomID() -> String { AktarHex.string((0..<16).map { _ in UInt8.random(in: 0...255) }) }
}

public enum LsText {
    public static let typeLabel = "LocalSend"

    /// Cihaz alt yazisi: duyurulan protokol https degilse sifresiz oldugu belirtilir.
    public static func subtitle(_ proto: String) -> String {
        proto == "https" ? typeLabel : typeLabel + String(localized: " · şifresiz")
    }

    /// deviceType -> SF Symbols adi.
    public static func glyph(_ deviceType: String?) -> String {
        switch deviceType {
        case "mobile": "smartphone"
        case "web": "globe"
        case "server", "headless": "server.rack"
        default: "desktopcomputer"
        }
    }
}

/// `Transfer-Encoding: chunked` govdesi icin akisli cozucu (LocalSend istemcileri bazen chunked yollar).
public struct LsChunkedDecoder: Sendable {
    private enum State: Sendable { case size, data(Int), dataEnd, trailer, done }
    private var state: State = .size
    private var line = Data()
    private var trailerLine = Data()

    public private(set) var failed = false
    public var finished: Bool { if case .done = state { return true }; return false }
    /// Govdenin bitisinden sonra gelen (bir sonraki istege ait) baytlar.
    public private(set) var leftover = Data()

    public init() {}

    /// Girdiyi tuketir; cozulmus govde parcalarini dondurur. Bozuk girdide `failed` olur.
    public mutating func feed(_ input: Data) -> [Data] {
        var out: [Data] = []
        var i = input.startIndex
        while i < input.endIndex, !failed {
            switch state {
            case .size:
                let b = input[i]; i = input.index(after: i)
                if b == 10 {
                    var text = String(data: line, encoding: .ascii) ?? ""
                    line = Data()
                    if text.hasSuffix("\r") { text.removeLast() }
                    let hex = text.split(separator: ";", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
                    guard let n = Int(hex, radix: 16), n >= 0, n < (1 << 31) else { failed = true; break }
                    state = n == 0 ? .trailer : .data(n)
                } else {
                    line.append(b)
                    if line.count > 1024 { failed = true }
                }
            case .data(let left):
                let take = min(left, input.distance(from: i, to: input.endIndex))
                let end = input.index(i, offsetBy: take)
                out.append(Data(input[i..<end]))
                i = end
                state = take == left ? .dataEnd : .data(left - take)
            case .dataEnd:
                // Veri sonrasi CRLF
                let b = input[i]; i = input.index(after: i)
                if b == 10 { state = .size } else if b != 13 { failed = true }
            case .trailer:
                // Bos satira kadar (0 parcasindan sonra) oku
                let b = input[i]; i = input.index(after: i)
                if b == 10 {
                    let empty = trailerLine.isEmpty || trailerLine == Data([13])
                    trailerLine = Data()
                    if empty { state = .done; leftover = Data(input[i...]); return out }
                } else {
                    trailerLine.append(b)
                    if trailerLine.count > 8192 { failed = true }
                }
            case .done:
                leftover.append(contentsOf: input[i...]); return out
            }
        }
        return out
    }
}
