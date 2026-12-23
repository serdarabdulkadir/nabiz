import Foundation

// Tarayicidan aktar: kucuk elle HTTP/1.1 ayristirici (docs/protokol.md bolum 14).
// Yalniz istek basligi ayristirilir; govde Content-Length kadar baglanti katmaninda okunur (chunked yok).

public struct HTTPRequestHead: Sendable, Equatable {
    public var method: String
    /// Ham hedef (yol + sorgu), HMAC icin aynen kullanilir.
    public var target: String
    public var path: String
    public var query: [String: String]
    /// Kucuk harfli adlar.
    public var headers: [String: String]
    public var keepAlive: Bool
    public var contentLength: Int
    /// Yalniz `allowChunked: true` ile ayristirilinca (LocalSend): govde `Transfer-Encoding: chunked`.
    public var chunked: Bool = false

    public func header(_ name: String) -> String? { headers[name.lowercased()] }
}

public enum HTTPParseResult: Sendable, Equatable {
    case needMore
    /// `consumed`: basligin (bos satir dahil) bayt uzunlugu.
    case head(HTTPRequestHead, consumed: Int)
    case invalid
}

public enum HTTPHeadParser {
    public static let maxHead = 16 * 1024
    private static let crlf2 = Data([13, 10, 13, 10])

    public static func parse(_ buffer: Data, allowChunked: Bool = false) -> HTTPParseResult {
        guard let r = buffer.range(of: crlf2) else {
            return buffer.count > maxHead ? .invalid : .needMore
        }
        let headLen = buffer.distance(from: buffer.startIndex, to: r.upperBound)
        guard headLen <= maxHead else { return .invalid }
        let headData = buffer[buffer.startIndex..<r.lowerBound]
        guard let text = String(data: headData, encoding: .utf8) ?? String(data: headData, encoding: .isoLatin1) else { return .invalid }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return .invalid }
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .invalid }
        let method = String(first[0]).uppercased()
        let target = String(first[1])
        guard target.hasPrefix("/") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines where !line.isEmpty {
            guard let c = line.firstIndex(of: ":") else { return .invalid }
            let name = line[line.startIndex..<c].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .invalid }
            headers[name] = value
        }
        var chunked = false
        if let te = headers["transfer-encoding"] {   // Tarayici yolunda chunked desteklenmez; LocalSend yolunda `allowChunked`
            guard allowChunked, te.lowercased() == "chunked" else { return .invalid }
            chunked = true
        }
        var length = 0
        if !chunked, let cl = headers["content-length"] {
            guard let n = Int(cl), n >= 0 else { return .invalid }
            length = n
        }
        var path = target
        var query: [String: String] = [:]
        if let q = target.firstIndex(of: "?") {
            path = String(target[target.startIndex..<q])
            for pair in target[target.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let k = kv.first else { continue }
                let key = String(k).removingPercentEncoding ?? String(k)
                let val = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                query[key] = val
            }
        }
        let conn = headers["connection"]?.lowercased()
        let is11 = first[2] == "HTTP/1.1"
        let keep = is11 ? conn != "close" : conn == "keep-alive"
        return .head(HTTPRequestHead(method: method, target: target, path: path, query: query, headers: headers,
                                     keepAlive: keep, contentLength: length, chunked: chunked), consumed: headLen)
    }
}

public enum HTTPResponseBuilder {
    public static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 422: "Unprocessable Entity"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }

    public static func make(status: Int, contentType: String = "application/octet-stream", body: Data = Data(),
                            keepAlive: Bool) -> Data {
        var h = "HTTP/1.1 \(status) \(reason(status))\r\n"
        h += "Content-Type: \(contentType)\r\n"
        h += "Content-Length: \(body.count)\r\n"
        h += "Cache-Control: no-store\r\n"
        h += "X-Content-Type-Options: nosniff\r\n"
        h += "Referrer-Policy: no-referrer\r\n"
        h += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        var d = Data(h.utf8)
        d.append(body)
        return d
    }
}
