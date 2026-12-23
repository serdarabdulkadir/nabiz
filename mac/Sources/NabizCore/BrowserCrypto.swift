import Foundation
import CryptoKit

// Tarayicidan aktar sifreleme (docs/protokol.md bolum 14). Tarayici http'de crypto.subtle kullanamaz;
// ayni islemler sayfaya gomulu saf JS'de (BrowserJS.swift) yapilir ve testte bununla karsilastirilir.

public struct BrowserKeys: Sendable {
    /// Parca ve JSON govdesi sifreleme anahtari (ChaCha20-Poly1305).
    public let enc: SymmetricKey
    /// Istek imzasi anahtari (HMAC-SHA256).
    public let mac: SymmetricKey

    /// QR anahtarindan (32 bayt) HMAC ile iki alt anahtar turetilir.
    public init(master: Data) {
        let m = SymmetricKey(data: master)
        enc = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data("nabiz/tarayici/v1/sifre".utf8), using: m)))
        mac = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data("nabiz/tarayici/v1/imza".utf8), using: m)))
    }

    /// Tarayici basina anahtar: HKDF-SHA256(ikm = X25519 ortak sir, salt = QR anahtari, info = "nabiz/tarayici/v1|" + cid, L = 64)
    /// -> ilk 32 bayt enc, son 32 bayt mac.
    public init(shared: Data, master: Data, cid: String) {
        let okm = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: shared), salt: master,
                                         info: Data("nabiz/tarayici/v1|\(cid)".utf8), outputByteCount: 64)
        let b = okm.withUnsafeBytes { Data($0) }
        enc = SymmetricKey(data: b.prefix(32))
        mac = SymmetricKey(data: b.suffix(32))
    }
}

public enum Base64URL {
    public static func encode(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}

public enum BrowserCryptoError: Error, Equatable, Sendable { case gecersiz }

public enum BrowserCrypto {
    /// Parca boyutu (acik metin): 1 MiB.
    public static let chunkSize = 1_048_576
    /// 0 = tarayicidan Mac'e (yukleme), 1 = Mac'ten tarayiciya (indirme).
    public enum Dir: UInt8, Sendable { case up = 0, down = 1 }

    /// nonce = 4 bayt sifir || uint32 BE ((dir << 31) | fid) || uint32 BE parca no.
    /// `fid` Mac tarafindan oturum boyunca benzersiz atanir (her tarayicinin kendi anahtari var; fid yine de global benzersiz).
    public static func chunkNonce(dir: Dir, fid: UInt32, n: UInt32) -> Data {
        let hi = (UInt32(dir.rawValue) << 31) | (fid & 0x7FFF_FFFF)
        var d = Data(count: 4)
        for v in [hi, n] { for s in [24, 16, 8, 0] { d.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
        return d
    }

    /// AAD = UTF-8 "c|u|<fid>|<n>" (yukleme) ya da "c|d|<fid>|<n>" (indirme).
    public static func chunkAAD(dir: Dir, fid: UInt32, n: UInt32) -> Data {
        Data("c|\(dir == .up ? "u" : "d")|\(fid & 0x7FFF_FFFF)|\(n)".utf8)
    }

    /// Cikti: sifreli metin || 16 bayt etiket.
    public static func sealChunk(_ plain: Data, key: SymmetricKey, dir: Dir, fid: UInt32, n: UInt32) throws -> Data {
        let nonce = try ChaChaPoly.Nonce(data: chunkNonce(dir: dir, fid: fid, n: n))
        let box = try ChaChaPoly.seal(plain, using: key, nonce: nonce, authenticating: chunkAAD(dir: dir, fid: fid, n: n))
        return box.ciphertext + box.tag
    }

    public static func openChunk(_ sealed: Data, key: SymmetricKey, dir: Dir, fid: UInt32, n: UInt32) throws -> Data {
        guard sealed.count >= 16 else { throw BrowserCryptoError.gecersiz }
        let s = Data(sealed)
        let nonce = try ChaChaPoly.Nonce(data: chunkNonce(dir: dir, fid: fid, n: n))
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: s.prefix(s.count - 16), tag: s.suffix(16))
        do { return try ChaChaPoly.open(box, using: key, authenticating: chunkAAD(dir: dir, fid: fid, n: n)) }
        catch { throw BrowserCryptoError.gecersiz }
    }

    /// JSON govdesi: nonce (12 bayt, rastgele) || sifreli metin || etiket. AAD istekte "j|YONTEM|hedef|sayac", yanitta "r|sayac".
    public static func sealJSON(_ plain: Data, key: SymmetricKey, aad: String, nonce: Data? = nil) throws -> Data {
        let n = try nonce.map { try ChaChaPoly.Nonce(data: $0) } ?? ChaChaPoly.Nonce()
        let box = try ChaChaPoly.seal(plain, using: key, nonce: n, authenticating: Data(aad.utf8))
        return Data(n) + box.ciphertext + box.tag
    }

    public static func openJSON(_ sealed: Data, key: SymmetricKey, aad: String) throws -> Data {
        let s = Data(sealed)
        guard s.count >= 28 else { throw BrowserCryptoError.gecersiz }
        do {
            let box = try ChaChaPoly.SealedBox(nonce: ChaChaPoly.Nonce(data: s.prefix(12)),
                                               ciphertext: s.dropFirst(12).dropLast(16), tag: s.suffix(16))
            return try ChaChaPoly.open(box, using: key, authenticating: Data(aad.utf8))
        } catch { throw BrowserCryptoError.gecersiz }
    }
}

public enum BrowserAuth {
    private static func message(_ method: String, _ target: String, _ cid: String, _ counter: UInt64) -> Data {
        Data("\(method)|\(target)|\(cid)|\(counter)".utf8)
    }

    /// HMAC-SHA256(macKey, "YONTEM|hedef|cid|sayac"), kucuk harf hex. `cid` imzaya dahildir.
    public static func signature(mac: SymmetricKey, method: String, target: String, cid: String, counter: UInt64) -> String {
        AktarHex.string(HMAC<SHA256>.authenticationCode(for: message(method, target, cid, counter), using: mac))
    }

    public static func verify(mac: SymmetricKey, method: String, target: String, cid: String, counter: UInt64, signature hex: String) -> Bool {
        guard hex.count == 64, let bytes = unhex(hex) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(bytes, authenticating: message(method, target, cid, counter), using: mac)
    }

    static func unhex(_ s: String) -> Data? {
        var d = Data(); var i = s.startIndex
        while i < s.endIndex {
            guard let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex), let b = UInt8(s[i..<j], radix: 16) else { return nil }
            d.append(b); i = j
        }
        return d
    }
}

/// Tekrar korumasi: sayac her tarayici icin yalniz bir kez kabul edilir. Sinirli bellek:
/// cok eski sayaclar (alt sinirin altindakiler) reddedilir.
public struct BrowserReplayGuard: Sendable {
    private var seen = Set<UInt64>()
    private var low: UInt64 = 0
    private let limit: Int

    public init(limit: Int = 4096) { self.limit = limit }

    public mutating func accept(_ c: UInt64) -> Bool {
        guard c > low, !seen.contains(c) else { return false }
        seen.insert(c)
        if seen.count > limit {
            let sorted = seen.sorted()
            let drop = sorted.prefix(limit / 4)
            if let top = drop.last { low = top }
            seen.subtract(drop)
        }
        return true
    }
}

public enum BrowserLink {
    /// http://<ip>:<port>/#k=<base64url 32 bayt>&s=<oturum id>
    public static func url(host: String, port: UInt16, key: Data, session: String) -> String {
        "http://\(host):\(port)/#k=\(Base64URL.encode(key))&s=\(session)"
    }
}

public enum BrowserUA {
    /// Kullanici ajanindan kisa ad ve SF Symbol glifi tahmini.
    public static func guess(_ ua: String?) -> (name: String, glyph: String) {
        let u = ua ?? ""
        let os: (String, String)
        if u.contains("iPhone") { os = ("iPhone", "iphone") }
        else if u.contains("iPad") { os = ("iPad", "ipad") }
        else if u.contains("Android") { os = ("Android", "smartphone") }
        else if u.contains("Windows") { os = ("Windows", "pc") }
        else if u.contains("Linux") || u.contains("X11") { os = ("Linux", "desktopcomputer") }
        else if u.contains("Macintosh") { os = ("Mac", "laptopcomputer") }
        else { os = (String(localized: "Tarayıcı"), "globe") }
        let browser: String
        if u.contains("Edg/") || u.contains("EdgA/") || u.contains("EdgiOS/") { browser = "Edge" }
        else if u.contains("Firefox/") || u.contains("FxiOS/") { browser = "Firefox" }
        else if u.contains("CriOS/") || u.contains("Chrome/") { browser = "Chrome" }
        else if u.contains("Safari/") { browser = "Safari" }
        else { browser = "" }
        let name = browser.isEmpty || os.0 == String(localized: "Tarayıcı") ? os.0 : "\(os.0) · \(browser)"
        return (name, os.1)
    }
}
