import Testing
import Foundation
import CryptoKit
import JavaScriptCore
@testable import NabizCore

// Tarayicidan aktar (docs/protokol.md bolum 14): RFC 8439 vektoru, JS == Swift, HTTP ayristirici, HMAC, parca birlestirme, hub akisi.

private func unhex(_ s: String) -> Data { BrowserAuth.unhex(s)! }
private func hex(_ d: Data) -> String { AktarHex.string(d) }

private func tempDir() throws -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-browser-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

private let master = Data((0..<32).map { UInt8($0) })

@Suite("Tarayici: sifreleme") struct BrowserCryptoTests {
    @Test func rfc8439Vektoru() throws {
        let key = SymmetricKey(data: unhex("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f"))
        let nonce = try ChaChaPoly.Nonce(data: unhex("070000004041424344454647"))
        let aad = unhex("50515253c0c1c2c3c4c5c6c7")
        let pt = Data("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let box = try ChaChaPoly.seal(pt, using: key, nonce: nonce, authenticating: aad)
        #expect(hex(box.ciphertext + box.tag) == "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b61161ae10b594f09e26a7e902ecbd0600691")
    }

    @Test func jsVeSwiftAyniCikti() throws {
        let ctx = try #require(JSContext())
        ctx.exceptionHandler = { _, e in Issue.record("JS hata: \(String(describing: e))") }
        ctx.evaluateScript(BrowserJS.crypto)
        func js(_ s: String) -> String { ctx.evaluateScript(s)?.toString() ?? "" }
        let C = "NabizCrypto"

        // RFC 8439 vektoru JS'de
        let rfc = js("var C=\(C); C.toHex(C.seal(C.fromHex('808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'),C.fromHex('070000004041424344454647'),C.fromHex('50515253c0c1c2c3c4c5c6c7'),C.utf8(\"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.\")))")
        #expect(rfc.hasPrefix("d31a8d34648e60db7b86afbc53ef7ec2a4aded51") && rfc.hasSuffix("0600691"))

        // Anahtar turetme + imza
        let keys = BrowserKeys(master: master)
        let encHex = keys.enc.withUnsafeBytes { hex(Data($0)) }
        let macHex = keys.mac.withUnsafeBytes { hex(Data($0)) }
        #expect(js("var K=\(C).keys(\(C).fromHex('\(hex(master))')); \(C).toHex(K.enc)") == encHex)
        #expect(js("\(C).toHex(K.mac)") == macHex)
        let sig = BrowserAuth.signature(mac: keys.mac, method: "PUT", target: "/api/parca?f=3&n=7", cid: "abc123", counter: 1_700_000_000_123_456)
        #expect(js("\(C).sign(K.mac,'PUT','/api/parca?f=3&n=7','abc123',1700000000123456)") == sig)

        // Parca: bir tam ve bir kismi uzunluk, iki yon
        for (len, dir, f, n) in [(1_048_576, 0, 5, 3), (777, 1, 9, 0), (0, 0, 1, 0)] {
            let pt = Data((0..<len).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
            let swiftSealed = try BrowserCrypto.sealChunk(pt, key: keys.enc, dir: dir == 0 ? .up : .down, fid: UInt32(f), n: UInt32(n))
            ctx.setObject(hex(pt), forKeyedSubscript: "ptHex" as NSString)
            #expect(js("\(C).toHex(\(C).sealChunk(K.enc,\(dir),\(f),\(n),\(C).fromHex(ptHex)))") == hex(swiftSealed))
            // JS ile ac
            ctx.setObject(hex(swiftSealed), forKeyedSubscript: "boxHex" as NSString)
            #expect(js("\(C).toHex(\(C).openChunk(K.enc,\(dir),\(f),\(n),\(C).fromHex(boxHex)))") == hex(pt))
        }

        // JSON: sabit nonce ile ayni cikti, Swift JS'nin sifresini acar
        let nonce = Data(0..<12)
        let plain = Data(#"{"ad":"Fotoğraf.heic","boyut":12}"#.utf8)
        let sw = try BrowserCrypto.sealJSON(plain, key: keys.enc, aad: "j|POST|/api/teklif|42", nonce: nonce)
        ctx.setObject(hex(plain), forKeyedSubscript: "pj" as NSString)
        #expect(js("\(C).toHex(\(C).sealJson(K.enc,'j|POST|/api/teklif|42',\(C).fromHex(pj),\(C).fromHex('\(hex(nonce))')))") == hex(sw))
        #expect(try BrowserCrypto.openJSON(sw, key: keys.enc, aad: "j|POST|/api/teklif|42") == plain)

        // SHA-256 akisli (cok parcali) == CryptoKit
        let big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        ctx.setObject(hex(big), forKeyedSubscript: "bigHex" as NSString)
        #expect(js("var b=\(C).fromHex(bigHex),s=new \(C).Sha256(); s.update(b.subarray(0,1)); s.update(b.subarray(1,99999)); s.update(b.subarray(99999)); \(C).toHex(s.digest())") == hex(Data(SHA256.hash(data: big))))
    }

    @Test func nonceVeAad() {
        #expect(hex(BrowserCrypto.chunkNonce(dir: .up, fid: 1, n: 2)) == "000000000000000100000002")
        #expect(hex(BrowserCrypto.chunkNonce(dir: .down, fid: 1, n: 2)) == "000000008000000100000002")
        #expect(String(data: BrowserCrypto.chunkAAD(dir: .down, fid: 12, n: 3), encoding: .utf8) == "c|d|12|3")
    }

    @Test func bozukVeYanlisAnahtarReddedilir() throws {
        let k = BrowserKeys(master: master)
        let pt = Data("merhaba".utf8)
        var s = try BrowserCrypto.sealChunk(pt, key: k.enc, dir: .up, fid: 1, n: 0)
        #expect(try BrowserCrypto.openChunk(s, key: k.enc, dir: .up, fid: 1, n: 0) == pt)
        #expect(throws: BrowserCryptoError.self) { try BrowserCrypto.openChunk(s, key: k.enc, dir: .up, fid: 1, n: 1) }
        #expect(throws: BrowserCryptoError.self) { try BrowserCrypto.openChunk(s, key: k.enc, dir: .down, fid: 1, n: 0) }
        #expect(throws: BrowserCryptoError.self) { try BrowserCrypto.openChunk(s, key: k.mac, dir: .up, fid: 1, n: 0) }
        s[s.startIndex] ^= 1
        #expect(throws: BrowserCryptoError.self) { try BrowserCrypto.openChunk(s, key: k.enc, dir: .up, fid: 1, n: 0) }
    }
}

@Suite("Tarayici: HTTP ve kimlik") struct BrowserHTTPTests {
    @Test func basitGet() {
        let raw = Data("GET /api/gelen?x=1&ad=a%20b HTTP/1.1\r\nHost: x\r\nX-Nabiz-Oturum: abc\r\n\r\n".utf8)
        guard case .head(let h, let consumed) = HTTPHeadParser.parse(raw) else { Issue.record("ayristirilamadi"); return }
        #expect(consumed == raw.count)
        #expect(h.method == "GET" && h.path == "/api/gelen" && h.target == "/api/gelen?x=1&ad=a%20b")
        #expect(h.query["x"] == "1" && h.query["ad"] == "a b")
        #expect(h.header("X-NABIZ-OTURUM") == "abc")
        #expect(h.keepAlive && h.contentLength == 0)
    }

    @Test func putGovdeKalir() {
        let raw = Data("PUT /api/parca?f=1&n=0 HTTP/1.1\r\nContent-Length: 5\r\nConnection: close\r\n\r\nHELLO".utf8)
        guard case .head(let h, let consumed) = HTTPHeadParser.parse(raw) else { Issue.record("ayristirilamadi"); return }
        #expect(h.contentLength == 5 && !h.keepAlive)
        #expect(raw.count - consumed == 5)
    }

    @Test func eksikGecersizVeSinirlar() {
        #expect(HTTPHeadParser.parse(Data("GET / HTTP/1.1\r\nHost: x\r\n".utf8)) == .needMore)
        #expect(HTTPHeadParser.parse(Data("BOZUK\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPHeadParser.parse(Data("GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPHeadParser.parse(Data("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPHeadParser.parse(Data(repeating: 65, count: HTTPHeadParser.maxHead + 10)) == .invalid)
        // HTTP/1.0 varsayilan kapali
        if case .head(let h, _) = HTTPHeadParser.parse(Data("GET / HTTP/1.0\r\n\r\n".utf8)) { #expect(!h.keepAlive) } else { Issue.record("1.0") }
    }

    @Test func yanitBicimi() {
        let d = HTTPResponseBuilder.make(status: 200, contentType: "text/plain", body: Data("ab".utf8), keepAlive: true)
        let s = String(decoding: d, as: UTF8.self)
        #expect(s.hasPrefix("HTTP/1.1 200 OK\r\n") && s.contains("Content-Length: 2\r\n") && s.hasSuffix("\r\n\r\nab"))
    }

    @Test func hmacDogrulama() {
        let k = BrowserKeys(master: master)
        let sig = BrowserAuth.signature(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 7)
        #expect(sig.count == 64)
        #expect(BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 7, signature: sig))
        #expect(!BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c2", counter: 7, signature: sig))   // cid imzada
        #expect(!BrowserAuth.verify(mac: k.mac, method: "POST", target: "/api/gelen", cid: "c1", counter: 7, signature: sig))
        #expect(!BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen?x", cid: "c1", counter: 7, signature: sig))
        #expect(!BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 8, signature: sig))
        #expect(!BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 7, signature: String(repeating: "0", count: 64)))
        #expect(!BrowserAuth.verify(mac: k.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 7, signature: "zz"))
        let other = BrowserKeys(master: Data(repeating: 9, count: 32))
        #expect(!BrowserAuth.verify(mac: other.mac, method: "GET", target: "/api/gelen", cid: "c1", counter: 7, signature: sig))
    }

    @Test func tekrarKorumasi() {
        var g = BrowserReplayGuard(limit: 8)
        let a = g.accept(10), b = g.accept(12), c = g.accept(11)
        #expect(a && b && c)
        let d = g.accept(12)
        #expect(!d)
        for i in 100..<120 { let ok = g.accept(UInt64(i)); #expect(ok) }
        let e = g.accept(105), f = g.accept(10)
        #expect(!e)   // sinirdan sonra da tekrar reddedilir
        #expect(!f)   // cok eski
    }

    @Test func yardimcilar() {
        #expect(Base64URL.decode(Base64URL.encode(master)) == master)
        #expect(!Base64URL.encode(Data([0xfb, 0xff, 0xfe])).contains(where: { "+/=".contains($0) }))
        let u = BrowserLink.url(host: "192.168.1.20", port: 47824, key: master, session: "ab12")
        #expect(u.hasPrefix("http://192.168.1.20:47824/#k=") && u.hasSuffix("&s=ab12"))
        #expect(BrowserUA.guess("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit Version/18.0 Mobile Safari/604.1").glyph == "iphone")
        #expect(BrowserUA.guess("Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120 Safari/537 Edg/120").name == "Windows · Edge")
        #expect(BrowserUA.guess("Mozilla/5.0 (X11; Linux x86_64; rv:120.0) Gecko Firefox/120.0").name == "Linux · Firefox")
        #expect(BrowserUA.guess(nil).glyph == "globe")
    }
}

@Suite("Tarayici: X25519 ve tarayici anahtari") struct BrowserX25519Tests {
    // RFC 7748 bolum 5.2 ve 6.1
    private let vec52: [(k: String, u: String, out: String)] = [
        ("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4", "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c",
         "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552"),
        ("4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d", "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493",
         "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957")]
    private let alicePriv = "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"
    private let alicePub = "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"
    private let bobPriv = "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"
    private let bobPub = "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"
    private let shared = "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"

    private func jsCtx() throws -> JSContext {
        let ctx = try #require(JSContext())
        ctx.exceptionHandler = { _, e in Issue.record("JS hata: \(String(describing: e))") }
        ctx.evaluateScript(BrowserJS.crypto)
        return ctx
    }

    @Test func jsRfc7748Vektorleri() throws {
        let ctx = try jsCtx()
        func js(_ s: String) -> String { ctx.evaluateScript(s)?.toString() ?? "" }
        for v in vec52 {
            #expect(js("var C=NabizCrypto; C.toHex(C.x25519(C.fromHex('\(v.k)'),C.fromHex('\(v.u)')))") == v.out)
        }
        #expect(js("var C=NabizCrypto,b=new Uint8Array(32); b[0]=9; C.toHex(C.x25519(b,b))") == "422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079")
        #expect(js("C.toHex(C.keyPair(C.fromHex('\(alicePriv)')).pub)") == alicePub)
        #expect(js("C.toHex(C.keyPair(C.fromHex('\(bobPriv)')).pub)") == bobPub)
        #expect(js("C.toHex(C.x25519(C.fromHex('\(alicePriv)'),C.fromHex('\(bobPub)')))") == shared)
        #expect(js("C.toHex(C.x25519(C.fromHex('\(bobPriv)'),C.fromHex('\(alicePub)')))") == shared)
    }

    @Test func swiftRfc7748Vektorleri() throws {
        for v in vec52 {
            let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: unhex(v.k))
            let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: unhex(v.u))
            #expect(try hex(priv.sharedSecretFromKeyAgreement(with: pub).withUnsafeBytes { Data($0) }) == v.out)
        }
        let a = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: unhex(alicePriv))
        let b = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: unhex(bobPriv))
        #expect(hex(a.publicKey.rawRepresentation) == alicePub && hex(b.publicKey.rawRepresentation) == bobPub)
        #expect(try hex(a.sharedSecretFromKeyAgreement(with: b.publicKey).withUnsafeBytes { Data($0) }) == shared)
    }

    @Test func tarayiciAnahtariJSveSwiftAyni() throws {
        let ctx = try jsCtx()
        func js(_ s: String) -> String { ctx.evaluateScript(s)?.toString() ?? "" }
        let k = BrowserKeys(shared: unhex(shared), master: master, cid: "abc123")
        let encHex = k.enc.withUnsafeBytes { hex(Data($0)) }, macHex = k.mac.withUnsafeBytes { hex(Data($0)) }
        #expect(js("var C=NabizCrypto, T=C.tkeys(C.fromHex('\(shared)'),C.fromHex('\(hex(master))'),'abc123'); C.toHex(T.enc)") == encHex)
        #expect(js("C.toHex(T.mac)") == macHex)
        #expect(encHex != macHex)
        // cid degisince anahtar degisir; QR anahtarindan farklidir
        let k2 = BrowserKeys(shared: unhex(shared), master: master, cid: "abc124")
        #expect(k2.enc.withUnsafeBytes { hex(Data($0)) } != encHex)
        #expect(BrowserKeys(master: master).mac.withUnsafeBytes { hex(Data($0)) } != macHex)
        // base64url gidis donus
        #expect(js("C.toHex(C.fromB64u(C.toB64u(C.fromHex('\(hex(master))'))))") == hex(master))
        #expect(js("C.toB64u(C.fromHex('\(hex(master))'))") == Base64URL.encode(master))
    }
}

@Suite("Tarayici: parca birlestirme") struct BrowserUploadTests {
    private func data(_ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ ($0 >> 8)) }) }

    @Test func parcalarBirlesirShaVeTarih() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let k = BrowserKeys(master: master)
        let src = data(BrowserCrypto.chunkSize * 2 + 12345)
        let up = try BrowserUpload(fid: 4, aid: "aid-1", ad: "../foto.heic", boyut: Int64(src.count), degisme: 1_700_000_000, klasor: dir, encKey: k.enc)
        #expect(up.parcaSayisi == 3)
        func box(_ n: Int) throws -> Data {
            let a = n * BrowserCrypto.chunkSize, b = min(src.count, a + BrowserCrypto.chunkSize)
            return try BrowserCrypto.sealChunk(src[a..<b], key: k.enc, dir: .up, fid: 4, n: UInt32(n))
        }
        #expect(up.put(n: 1, body: try box(1), tamponIzni: false) == .sira(beklenen: 0))   // sira disi, tampon yok
        #expect(up.put(n: 0, body: try box(0)) == .tamam(alinan: UInt64(BrowserCrypto.chunkSize)))
        #expect(up.put(n: 0, body: try box(0)) == .tekrar(alinan: UInt64(BrowserCrypto.chunkSize)))
        var bozuk = try box(1); bozuk[bozuk.startIndex + 5] ^= 0xFF
        #expect(up.put(n: 1, body: bozuk) == .gecersiz)
        #expect(up.put(n: 1, body: try box(1)) == .tamam(alinan: UInt64(2 * BrowserCrypto.chunkSize)))
        #expect(up.put(n: 2, body: try box(2)) == .tamam(alinan: UInt64(src.count)))
        #expect(up.put(n: 3, body: try box(2)) == .gecersiz)
        let sha = hex(Data(SHA256.hash(data: src)))
        #expect(up.bitir(sha256: String(repeating: "0", count: 64), klasor: dir) == .shaUyusmuyor)

        // Yanlis sha dosyayi sildi: yeniden yukle, bu kez dogru
        let up2 = try BrowserUpload(fid: 4, aid: "aid-1", ad: "../foto.heic", boyut: Int64(src.count), degisme: 1_700_000_000, klasor: dir, encKey: k.enc)
        for n in 0..<3 { _ = up2.put(n: n, body: try box(n)) }
        guard case .tamam(let url)? = up2.bitir(sha256: sha, klasor: dir) else { Issue.record("bitmedi"); return }
        #expect(url.lastPathComponent == "foto.heic")
        #expect(try Data(contentsOf: url) == src)
        let mod = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        #expect(mod == Date(timeIntervalSince1970: 1_700_000_000))

        // Ayni ad: " (2)"
        let up3 = try BrowserUpload(fid: 5, aid: "aid-2", ad: "foto.heic", boyut: 3, degisme: nil, klasor: dir, encKey: k.enc)
        let tiny = Data([1, 2, 3])
        #expect(up3.put(n: 0, body: try BrowserCrypto.sealChunk(tiny, key: k.enc, dir: .up, fid: 5, n: 0)) == .tamam(alinan: 3))
        guard case .tamam(let u3)? = up3.bitir(sha256: hex(Data(SHA256.hash(data: tiny))), klasor: dir) else { Issue.record("3"); return }
        #expect(u3.lastPathComponent == "foto (2).heic")
    }

    /// Boru hatti: parcalar ters sirayla gelse de dosya dogru birlesir; pencere disi 409, tamponlu parcanin tekrari zararsiz.
    @Test func siraDisiParcalarTamponlanir() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let k = BrowserKeys(master: master)
        let cs = BrowserCrypto.chunkSize
        let src = data(cs * (BrowserUpload.reorderWindow + 1) + 77)
        let up = try BrowserUpload(fid: 9, aid: "aid-p", ad: "boru.bin", boyut: Int64(src.count), degisme: nil, klasor: dir, encKey: k.enc)
        let son = up.parcaSayisi - 1
        func box(_ n: Int) throws -> Data {
            let a = n * cs, b = min(src.count, a + cs)
            return try BrowserCrypto.sealChunk(src[a..<b], key: k.enc, dir: .up, fid: 9, n: UInt32(n))
        }
        #expect(up.put(n: BrowserUpload.reorderWindow, body: try box(BrowserUpload.reorderWindow)) == .sira(beklenen: 0))
        #expect(up.put(n: 3, body: try box(3)) == .tamam(alinan: 0))
        #expect(up.put(n: 3, body: try box(3)) == .tekrar(alinan: 0))
        var bozuk = try box(2); bozuk[bozuk.startIndex + 9] ^= 1
        #expect(up.put(n: 2, body: bozuk) == .gecersiz)                       // tampona da dogrulanmadan girmez
        #expect(up.tampondaki == cs)
        for n in [2, 1] { #expect(up.put(n: n, body: try box(n)) == .tamam(alinan: 0)) }
        #expect(up.bitir(sha256: hex(Data(SHA256.hash(data: src))), klasor: dir) == .eksik)   // tampon bosalmadan bitmez
        #expect(up.put(n: 0, body: try box(0)) == .tamam(alinan: UInt64(4 * cs)))
        #expect(up.tampondaki == 0)
        for n in 4...son { _ = up.put(n: n, body: try box(n)) }
        guard case .tamam(let url)? = up.bitir(sha256: hex(Data(SHA256.hash(data: src))), klasor: dir) else { Issue.record("bitmedi"); return }
        #expect(try Data(contentsOf: url) == src)
    }

    @Test func parcaYanlisFidIleReddedilir() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let k = BrowserKeys(master: master)
        let up = try BrowserUpload(fid: 1, aid: "a", ad: "x", boyut: 3, degisme: nil, klasor: dir, encKey: k.enc)
        let baskaFid = try BrowserCrypto.sealChunk(Data([1, 2, 3]), key: k.enc, dir: .up, fid: 2, n: 0)
        #expect(up.put(n: 0, body: baskaFid) == .gecersiz)
        let kisa = try BrowserCrypto.sealChunk(Data([1, 2]), key: k.enc, dir: .up, fid: 1, n: 0)
        #expect(up.put(n: 0, body: kisa) == .gecersiz)   // boyut uymuyor
        up.kapat(sil: true)
    }

    @Test func kaynakParcaSifreler() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let k = BrowserKeys(master: master)
        let src = data(BrowserCrypto.chunkSize + 99)
        let url = dir.appendingPathComponent("v.bin"); try src.write(to: url)
        let s = BrowserSource(url: url, boyut: UInt64(src.count))
        #expect(s.parcaSayisi == 2)
        var out = Data()
        for n in 0..<s.parcaSayisi {
            let sealed = try #require(s.sifreliParca(n: n, fid: 8, key: k.enc))
            out += try BrowserCrypto.openChunk(sealed, key: k.enc, dir: .down, fid: 8, n: UInt32(n))
        }
        #expect(out == src)
        #expect(s.sifreliParca(n: 2, fid: 8, key: k.enc) == nil)
    }
}

// MARK: Hub (uctan uca, ag olmadan)

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [BrowserEvent] = []
    func add(_ e: BrowserEvent) { lock.lock(); items.append(e); lock.unlock() }
    var all: [BrowserEvent] { lock.lock(); defer { lock.unlock() }; return items }
}

private final class FakeClient {
    let hub: BrowserHub
    let qr = BrowserKeys(master: master)
    /// Merhaba'dan sonra tarayiciya ozel anahtarlar (merhaba yapilmadiysa QR anahtari: istekler 401 olmali).
    private(set) var keys = BrowserKeys(master: master)
    let cid: String
    var counter: UInt64 = 1000
    let sid: String
    let priv = Curve25519.KeyAgreement.PrivateKey()
    init(hub: BrowserHub, cid: String = "abc123", sid: String = "sess1") { self.hub = hub; self.cid = cid; self.sid = sid }

    /// X25519 el sikisma (QR anahtariyla imzali / sifreli).
    @discardableResult
    func hello(pub: Data? = nil) throws -> BrowserReply {
        let (r, j) = try call("POST", "/api/merhaba", json: ["pub": Base64URL.encode(pub ?? priv.publicKey.rawRepresentation), "cid": cid],
                              signKeys: qr, sealKeys: qr)
        if r.status == 200, pub == nil, let p = (j?["pub"] as? String).flatMap({ Base64URL.decode($0) }) {
            let theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: p)
            let sh = try priv.sharedSecretFromKeyAgreement(with: theirs).withUnsafeBytes { Data($0) }
            keys = BrowserKeys(shared: sh, master: master, cid: cid)
        }
        return r
    }

    func call(_ method: String, _ target: String, json: [String: Any]? = nil, raw: Data? = nil, sig: String? = nil,
              counterOverride: UInt64? = nil, session: String? = nil, signKeys: BrowserKeys? = nil, sealKeys: BrowserKeys? = nil,
              cidHeader: String? = nil) throws -> (BrowserReply, [String: Any]?) {
        let c = counterOverride ?? { counter += 1; return counter }()
        let sk = sealKeys ?? keys
        var body = raw ?? Data()
        if let json {
            let plain = try JSONSerialization.data(withJSONObject: json)
            body = try BrowserCrypto.sealJSON(plain, key: sk.enc, aad: "j|\(method)|\(target)|\(c)")
        }
        let hc = cidHeader ?? cid
        let s = sig ?? BrowserAuth.signature(mac: (signKeys ?? keys).mac, method: method, target: target, cid: cid, counter: c)
        var head = "\(method) \(target) HTTP/1.1\r\nHost: x\r\nUser-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 18_0) Safari/604.1\r\n"
        head += "X-Nabiz-Oturum: \(session ?? sid)\r\nX-Nabiz-Tarayici: \(hc)\r\nX-Nabiz-Sayac: \(c)\r\nX-Nabiz-Imza: \(s)\r\n"
        head += "Content-Length: \(body.count)\r\n\r\n"
        guard case .head(let h, _) = HTTPHeadParser.parse(Data(head.utf8)) else { throw BrowserCryptoError.gecersiz }
        let reply = hub.handle(BrowserRequest(head: h, body: body, host: "192.168.1.5"))
        var obj: [String: Any]?
        if reply.contentType == "application/octet-stream", !reply.body.isEmpty, reply.status != 200 || target.hasPrefix("/api/indir") == false {
            if let plain = try? BrowserCrypto.openJSON(reply.body, key: sk.enc, aad: "r|\(c)") {
                obj = try JSONSerialization.jsonObject(with: plain) as? [String: Any]
            }
        }
        return (reply, obj)
    }
}

@Suite("Tarayici: hub akisi") struct BrowserHubTests {
    private func makeHub(dir: URL, auto: Bool = false, ttl: TimeInterval = 900, now: @escaping @Sendable () -> Date = { Date() }) -> (BrowserHub, EventLog) {
        let log = EventLog()
        let hub = BrowserHub(master: master, sessionID: "sess1", macName: "Test Mac", ttl: ttl, now: now,
                             destination: { dir }, autoAccept: { auto }, onEvent: { log.add($0) })
        return (hub, log)
    }

    @Test func sayfaAnahtarsizVeApiYetkisiz() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, _) = makeHub(dir: dir)
        let c = FakeClient(hub: hub)
        let raw = Data("GET / HTTP/1.1\r\nHost: x\r\n\r\n".utf8)
        guard case .head(let h, _) = HTTPHeadParser.parse(raw) else { return }
        let page = hub.handle(BrowserRequest(head: h, body: Data(), host: nil))
        let html = String(decoding: page.body, as: UTF8.self)
        #expect(page.status == 200 && html.contains("Test Mac") && html.contains("NabizCrypto") && !html.contains("cdn"))
        #expect(try c.call("GET", "/api/gelen", sig: String(repeating: "a", count: 64)).0.status == 401)
        #expect(try c.call("GET", "/api/gelen", session: "baska").0.status == 401)
        #expect(try c.call("GET", "/api/gelen").0.status == 401)   // merhaba yok: QR anahtariyla veri ucu 401
        #expect(try c.hello().status == 200)
        #expect(try c.call("GET", "/api/gelen").0.status == 200)
        let yanlisSayac = BrowserAuth.signature(mac: c.keys.mac, method: "GET", target: "/api/gelen", cid: c.cid, counter: 99)
        #expect(try c.call("GET", "/api/gelen", sig: yanlisSayac, counterOverride: 100).0.status == 401)   // imza sayaca uymuyor
        #expect(try c.call("GET", "/yok").0.status == 404)
    }

    @Test func tekrarVeSuresiDolan() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let clock = OSClock()
        let (hub, _) = makeHub(dir: dir, ttl: 60, now: { clock.now })
        let c = FakeClient(hub: hub)
        try c.hello()
        #expect(try c.call("GET", "/api/gelen", counterOverride: 2000).0.status == 200)
        #expect(try c.call("GET", "/api/gelen", counterOverride: 2000).0.status == 401)   // tekrar
        clock.advance(30)
        #expect(try c.call("GET", "/api/gelen").0.status == 200)                          // kayan sure uzar
        clock.advance(59)
        #expect(try c.call("GET", "/api/gelen").0.status == 200)
        clock.advance(61)
        #expect(try c.call("GET", "/api/gelen").0.status == 401)
    }

    @Test func izinTeklifYuklemeVeIndirme() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, log) = makeHub(dir: dir)
        let c = FakeClient(hub: hub)

        // Yeni tarayici: merhaba -> olay gelir; bekliyor, diger uclar 403
        #expect(try c.hello().status == 200)
        let (r0, j0) = try c.call("GET", "/api/gelen")
        #expect(r0.status == 200 && j0?["durum"] as? String == "bekliyor" && j0?["mac"] as? String == "Test Mac")
        #expect(log.all.contains { if case .clientNew(_, let name, let glyph, _) = $0 { name.hasPrefix("iPhone") && glyph == "iphone" } else { false } })
        #expect(try c.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "a", "boyut": 1]]]).0.status == 403)

        hub.allow(cid: c.cid, true)
        #expect(try c.call("GET", "/api/gelen").1?["durum"] as? String == "izinli")

        // Teklif: Mac onayi bekler
        let src = Data((0..<(BrowserCrypto.chunkSize + 500)).map { UInt8(truncatingIfNeeded: $0 &* 3) })
        let (rt, jt) = try c.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "a/b.bin", "boyut": src.count, "tur": "application/x-bin", "degisme": 1_650_000_000]]])
        #expect(rt.status == 200 && jt?["durum"] as? String == "bekliyor")
        let aid = try #require(jt?["aid"] as? String)
        #expect(try c.call("GET", "/api/teklif?aid=\(aid)").1?["durum"] as? String == "bekliyor")
        #expect(try c.call("PUT", "/api/parca?f=0&n=0", raw: Data(count: 32)).0.status == 404)   // henuz kabul yok

        hub.decide(aid: aid, accept: true)
        let (_, jd) = try c.call("GET", "/api/teklif?aid=\(aid)")
        #expect(jd?["durum"] as? String == "kabul")
        let fid = try #require(((jd?["dosyalar"] as? [[String: Any]])?.first?["f"] as? NSNumber)?.intValue)

        for n in 0..<2 {
            let a = n * BrowserCrypto.chunkSize, b = min(src.count, a + BrowserCrypto.chunkSize)
            let box = try BrowserCrypto.sealChunk(src[a..<b], key: c.keys.enc, dir: .up, fid: UInt32(fid), n: UInt32(n))
            let (rp, jp) = try c.call("PUT", "/api/parca?f=\(fid)&n=\(n)", raw: box)
            #expect(rp.status == 200 && (jp?["alinan"] as? NSNumber)?.intValue == b)
        }
        let (rb, jb) = try c.call("POST", "/api/bitti", json: ["f": fid, "sha256": hex(Data(SHA256.hash(data: src)))])
        #expect(rb.status == 200 && jb?["durum"] as? String == "tamam")
        let saved = dir.appendingPathComponent("b.bin")
        #expect(try Data(contentsOf: saved) == src)
        #expect(log.all.contains { if case .offerDone(_, let f) = $0 { f == 0 } else { false } })

        // Mac -> tarayici
        let out = dir.appendingPathComponent("gonder.dat")
        let payload = Data((0..<(BrowserCrypto.chunkSize + 7)).map { UInt8(truncatingIfNeeded: $0 &* 5) })
        try payload.write(to: out)
        let ids = hub.publish(cid: c.cid, files: [(out, "gonder.dat", "application/octet-stream", UInt64(payload.count), nil)])
        let (_, jg) = try c.call("GET", "/api/gelen")
        let item = try #require((jg?["dosyalar"] as? [[String: Any]])?.first)
        #expect(item["f"] as? Int == ids[0] && item["parcalar"] as? Int == 2 && item["ad"] as? String == "gonder.dat")
        var got = Data()
        for n in 0..<2 {
            let (r, _) = try c.call("GET", "/api/indir?f=\(ids[0])&n=\(n)")
            #expect(r.status == 200)
            got += try BrowserCrypto.openChunk(r.body, key: c.keys.enc, dir: .down, fid: UInt32(ids[0]), n: UInt32(n))
        }
        #expect(got == payload)
        #expect(log.all.contains { if case .sendDone = $0 { true } else { false } })
        #expect(try c.call("GET", "/api/indir?f=\(ids[0])&n=2").0.status == 404)
        // Baska tarayici bu dosyayi goremez
        let other = FakeClient(hub: hub, cid: "diger9")
        try other.hello()
        hub.allow(cid: "diger9", true)
        #expect(try other.call("GET", "/api/gelen").1?["dosyalar"] as? [Any] == nil || (try other.call("GET", "/api/gelen").1?["dosyalar"] as? [Any])?.isEmpty == true)
        #expect(try other.call("GET", "/api/indir?f=\(ids[0])&n=0").0.status == 404)
    }

    @Test func unutIzniVeOturumuSilerYenidenIzinIster() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, log) = makeHub(dir: dir)
        let c = FakeClient(hub: hub)
        try c.hello()
        hub.allow(cid: c.cid, true)
        #expect(hub.state(of: c.cid) == .allowed)
        hub.forget(cid: c.cid)
        #expect(hub.state(of: c.cid) == nil)
        #expect(try c.call("GET", "/api/gelen").0.status == 401)   // eski oturum anahtari artik gecersiz
        hub.forget(cid: "olmayan")                                  // bilinmeyen cid sorunsuz
        // Tekrar gelirse yeni tarayici gibi: bekliyor + yeniden "izin ver?" olayi
        #expect(try c.hello().status == 200)
        #expect(hub.state(of: c.cid) == .pending)
        let yeni = log.all.filter { if case .clientNew = $0 { true } else { false } }.count
        #expect(yeni == 2)
        #expect(try c.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "a", "boyut": 1]]]).0.status == 403)
    }

    @Test func otomatikKabulVeShaHatasi() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, log) = makeHub(dir: dir, auto: true)
        let c = FakeClient(hub: hub)
        try c.hello()
        _ = try c.call("GET", "/api/gelen")
        hub.allow(cid: c.cid, true)
        let (_, jt) = try c.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "k.txt", "boyut": 3]]])
        #expect(jt?["durum"] as? String == "kabul")
        #expect(log.all.contains { if case .offer(_, _, _, let auto) = $0 { auto } else { false } })
        let aid = try #require(jt?["aid"] as? String)
        let (_, jd) = try c.call("GET", "/api/teklif?aid=\(aid)")
        let fid = try #require(((jd?["dosyalar"] as? [[String: Any]])?.first?["f"] as? NSNumber)?.intValue)
        let box = try BrowserCrypto.sealChunk(Data([1, 2, 3]), key: c.keys.enc, dir: .up, fid: UInt32(fid), n: 0)
        #expect(try c.call("PUT", "/api/parca?f=\(fid)&n=0", raw: box).0.status == 200)
        let (_, jb) = try c.call("POST", "/api/bitti", json: ["f": fid, "sha256": String(repeating: "0", count: 64)])
        #expect(jb?["durum"] as? String == "sha")
        // ayni fid bastan yuklenebilir
        #expect(try c.call("PUT", "/api/parca?f=\(fid)&n=0", raw: box).0.status == 200)
        let ok = hex(Data(SHA256.hash(data: Data([1, 2, 3]))))
        #expect(try c.call("POST", "/api/bitti", json: ["f": fid, "sha256": ok]).1?["durum"] as? String == "tamam")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("k.txt").path))
    }

    @Test func baskaTarayiciAnahtariylaVeQRAnahtariylaIstek401() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, log) = makeHub(dir: dir)
        let a = FakeClient(hub: hub, cid: "tarayiciA"), b = FakeClient(hub: hub, cid: "tarayiciB")
        #expect(try a.hello().status == 200 && b.hello().status == 200)
        hub.allow(cid: a.cid, true); hub.allow(cid: b.cid, true)
        #expect(log.all.filter { if case .clientNew = $0 { true } else { false } }.count == 2)
        // Iki tarayicinin anahtari farkli
        #expect(a.keys.mac.withUnsafeBytes { Data($0) } != b.keys.mac.withUnsafeBytes { Data($0) })
        #expect(try a.call("GET", "/api/gelen").0.status == 200)
        // B, A'nin cid'si ile ama kendi anahtariyla imzalar (cid imzada): 401
        let ctr: UInt64 = 5000
        let forged = BrowserAuth.signature(mac: b.keys.mac, method: "GET", target: "/api/gelen", cid: a.cid, counter: ctr)
        #expect(try a.call("GET", "/api/gelen", sig: forged, counterOverride: ctr).0.status == 401)
        // B, B'nin cid'si icin yaptigi imzayi A'nin cid basligina tasir: 401
        let own = BrowserAuth.signature(mac: b.keys.mac, method: "GET", target: "/api/gelen", cid: b.cid, counter: ctr + 1)
        #expect(try a.call("GET", "/api/gelen", sig: own, counterOverride: ctr + 1).0.status == 401)
        // QR anahtariyla (cid dahil dogru imza) veri ucu 401
        #expect(try a.call("GET", "/api/gelen", signKeys: a.qr).0.status == 401)
        #expect(try a.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "x", "boyut": 1]]], signKeys: a.qr, sealKeys: a.qr).0.status == 401)
        // Merhaba'yi tarayici anahtariyla imzalamak da 401
        #expect(try a.call("POST", "/api/merhaba", json: ["pub": Base64URL.encode(a.priv.publicKey.rawRepresentation), "cid": a.cid]).0.status == 401)
        // Ayni cid'ye farkli pub ile merhaba: anahtar degistirilemez (409); ayni pub: ayni yanit
        #expect(try a.hello(pub: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation).status == 409)
        #expect(try a.hello(pub: a.priv.publicKey.rawRepresentation).status == 200)
        #expect(try a.call("GET", "/api/gelen").0.status == 200)
        // Baska tarayicinin anahtariyla sifrelenmis govde acilamaz (400)
        a.keys.enc.withUnsafeBytes { _ in }
        let plain = try JSONSerialization.data(withJSONObject: ["dosyalar": [["ad": "x", "boyut": 1]]])
        let ctr2: UInt64 = 7000
        let body = try BrowserCrypto.sealJSON(plain, key: b.keys.enc, aad: "j|POST|/api/teklif|\(ctr2)")
        #expect(try a.call("POST", "/api/teklif", raw: body, counterOverride: ctr2).0.status == 400)
    }

    @Test func reddedilenTarayiciVeKapanis() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let (hub, _) = makeHub(dir: dir)
        let c = FakeClient(hub: hub)
        try c.hello()
        _ = try c.call("GET", "/api/gelen")
        hub.allow(cid: c.cid, false)
        #expect(try c.call("GET", "/api/gelen").1?["durum"] as? String == "reddedildi")
        #expect(try c.call("POST", "/api/teklif", json: ["dosyalar": [["ad": "a", "boyut": 1]]]).0.status == 403)
        hub.close()
        #expect(try c.call("GET", "/api/gelen").0.status == 401)
    }
}

private final class OSClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ s: TimeInterval) { lock.lock(); t = t.addingTimeInterval(s); lock.unlock() }
}
