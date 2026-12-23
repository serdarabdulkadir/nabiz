import Foundation
import CryptoKit

// Bulut oda (Cloudflare rolesi): kripto, cerceve ve adres yardimcilari. Ag yok. Belirtim: docs/protokol.md bolum 16.
// Sayfa tarafi web/public/index.html ("oda-kripto"); iki taraf web/test/vektor.json ile ayni ciktiyi verir.

public enum BulutOdaHata: Error, Equatable, Sendable { case gecersiz, tekrar }

public enum BulutOdaSabit {
    /// Dosya parcasi (acik metin) en cok 512 KiB.
    public static let parca = 524_288
    /// Gonderen, alicinin son onayindan en cok 16 MiB onde gider; alici her 8 MiB'da `tamam` yollar.
    public static let pencere: UInt64 = 16 << 20
    public static let onayAraligi: UInt64 = 8 << 20
    public static let maksMesaj = 1_048_576
    public static let hepsi: UInt32 = 0xFFFF_FFFF
    public static let maksMisafir = 8
    public static let info = Data("nabiz/oda/v1".utf8)
}

/// HKDF-SHA256(ikm = ECDH, salt = k, info = "nabiz/oda/v1", 64): gh = [0,32) misafir->host, hg = [32,64) host->misafir.
public struct BulutOdaAnahtar: Sendable {
    public let gh: SymmetricKey
    public let hg: SymmetricKey
    public let okm: Data

    public init(paylasilan: SharedSecret, k: Data) {
        let key = paylasilan.hkdfDerivedSymmetricKey(using: SHA256.self, salt: k, sharedInfo: BulutOdaSabit.info, outputByteCount: 64)
        let b = key.withUnsafeBytes { Data($0) }
        okm = b
        gh = SymmetricKey(data: b.prefix(32))
        hg = SymmetricKey(data: b.suffix(32))
    }
}

public enum BulutOdaKripto {
    /// HMAC-SHA256(k, "g" || misafirPub)
    public static func misafirMac(k: Data, pub: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data([0x67]) + pub, using: SymmetricKey(data: k)))
    }

    /// HMAC-SHA256(k, "h" || misafirPub || hostPub)
    public static func hostMac(k: Data, misafirPub: Data, hostPub: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data([0x68]) + misafirPub + hostPub, using: SymmetricKey(data: k)))
    }

    public static func misafirMacDogru(k: Data, pub: Data, mac: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: Data([0x67]) + pub, using: SymmetricKey(data: k))
    }

    /// `karsi`: karsi tarafin genel anahtari (65 bayt, sikistirilmamis X9.63).
    public static func anahtar(ozel: P256.KeyAgreement.PrivateKey, karsi: Data, k: Data) throws -> BulutOdaAnahtar {
        guard let pub = try? P256.KeyAgreement.PublicKey(x963Representation: karsi) else { throw BulutOdaHata.gecersiz }
        let s = try ozel.sharedSecretFromKeyAgreement(with: pub)
        return BulutOdaAnahtar(paylasilan: s, k: k)
    }

    static func nonce(_ sayac: UInt64) -> Data { Data(count: 4) + be64(sayac) }

    /// sayac(8 BE) || AES-256-GCM(nonce = 4 sifir || sayac, AAD = sayac) || etiket
    public static func muhurle(_ acik: Data, key: SymmetricKey, sayac: UInt64) throws -> Data {
        let c = be64(sayac)
        let box = try AES.GCM.seal(acik, using: key, nonce: AES.GCM.Nonce(data: nonce(sayac)), authenticating: c)
        return c + box.ciphertext + box.tag
    }

    /// Sayac `sonSayac`tan buyuk olmali (tekrar / geri sayac reddi).
    public static func ac(_ veri: Data, key: SymmetricKey, sonSayac: UInt64) throws -> (sayac: UInt64, acik: Data) {
        let v = Data(veri)
        guard v.count >= 24 else { throw BulutOdaHata.gecersiz }
        let sayac = rd64(v, 0)
        guard sayac > sonSayac else { throw BulutOdaHata.tekrar }
        let c = v.prefix(8)
        let govde = v.dropFirst(8)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce(sayac)),
                                            ciphertext: govde.dropLast(16), tag: govde.suffix(16))
            return (sayac, try AES.GCM.open(box, using: key, authenticating: c))
        } catch { throw BulutOdaHata.gecersiz }
    }

    static func be32(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }
    static func be64(_ v: UInt64) -> Data { Data((0..<8).map { UInt8((v >> UInt64(56 - $0 * 8)) & 0xFF) }) }
    /// `d` sifir tabanli olmali.
    static func rd32(_ d: Data, _ p: Int) -> UInt32 { (0..<4).reduce(UInt32(0)) { ($0 << 8) | UInt32(d[p + $1]) } }
    static func rd64(_ d: Data, _ p: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { ($0 << 8) | UInt64(d[p + $1]) } }
}

/// Sifreli icerik: ilk bayt tur. 0x01 JSON kontrol, 0x02 parca = fid(u32 BE) || ofset(u64 BE) || bayt (<= 512 KiB).
public enum BulutOdaIcerik: Equatable, Sendable {
    case json(Data)
    case parca(fid: UInt32, ofset: UInt64, bayt: Data)

    public var kodla: Data {
        switch self {
        case .json(let d): return Data([1]) + d
        case .parca(let fid, let ofset, let bayt): return Data([2]) + BulutOdaKripto.be32(fid) + BulutOdaKripto.be64(ofset) + bayt
        }
    }

    public static func coz(_ veri: Data) -> BulutOdaIcerik? {
        let d = Data(veri)
        guard let tur = d.first else { return nil }
        if tur == 1 { return .json(Data(d.dropFirst())) }
        if tur == 2, d.count >= 13 {
            let bayt = Data(d.dropFirst(13))
            guard bayt.count <= BulutOdaSabit.parca else { return nil }
            return .parca(fid: BulutOdaKripto.rd32(d, 1), ofset: BulutOdaKripto.rd64(d, 5), bayt: bayt)
        }
        return nil
    }

    public static func json(_ o: [String: Any]) -> BulutOdaIcerik? {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return nil }
        return .json(d)
    }
}

/// Role cercevesi: host -> misafir `hedef(u32 BE) || yuk`; misafir -> host `misafirNo(u32 BE) || yuk`.
public enum BulutOdaRole {
    public static func hostCercevesi(hedef: UInt32, yuk: Data) -> Data { BulutOdaKripto.be32(hedef) + yuk }

    public static func misafirCercevesiCoz(_ veri: Data) -> (no: UInt32, yuk: Data)? {
        let d = Data(veri)
        guard d.count >= 4 else { return nil }
        return (BulutOdaKripto.rd32(d, 0), Data(d.dropFirst(4)))
    }
}

public enum BulutOdaLink {
    /// 16 rastgele bayt -> 22 karakter base64url.
    public static func yeniOdaID() -> String { Base64URL.encode(rastgele(16)) }
    /// 32 rastgele bayt -> 43 karakter base64url.
    public static func yeniToken() -> String { Base64URL.encode(rastgele(32)) }

    public static func rastgele(_ n: Int) -> Data { SymmetricKey(size: SymmetricKeySize(bitCount: n * 8)).withUnsafeBytes { Data($0) } }

    static func kok(_ site: String) -> String {
        var s = site.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Sayfa adresi: https://<site>/#o=<oda>&k=<base64url k>. Anahtar URL parcasinda, siteye gitmez.
    public static func sayfa(site: String, oda: String, k: Data) -> String {
        "\(kok(site))/#o=\(oda)&k=\(Base64URL.encode(k))"
    }

    /// Host WebSocket adresi: wss://<site>/ws/<oda>?r=h (http -> ws, yerel deneme icin). Belirtec URL'de
    /// degil `Sec-WebSocket-Protocol` basliginda gider (`hostProtokol`), boylece erisim kayitlarina dusmez.
    public static func hostWS(site: String, oda: String) -> URL? {
        var s = kok(site)
        if s.hasPrefix("https://") { s = "wss://" + s.dropFirst(8) }
        else if s.hasPrefix("http://") { s = "ws://" + s.dropFirst(7) }
        else { return nil }
        return URL(string: "\(s)/ws/\(oda)?r=h")
    }

    /// Host belirteci alt protokolu: `nabiz.<token>` (Worker yanitta ayni degeri secer).
    public static func hostProtokol(token: String) -> String { "nabiz.\(token)" }
}
