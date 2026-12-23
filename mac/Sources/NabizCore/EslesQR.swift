import Foundation
import CryptoKit

// Belirtim: docs/protokol.md bolum 24 (QR eslesme ve kurulum).
// QR davet URL'i, tek kullanimlik jeton deposu ve `esles.qr` kaniti. Ag yok, birim testli.

public enum EslesQR {
    /// Jeton gecerlilik suresi (sn).
    public static let gecerlilikSn: TimeInterval = 600
    public static let jetonUzunlugu = 16

    /// kanit = HMAC-SHA256(key = jeton, msg = telefonPub(65) || macPub(65)).
    public static func kanit(jeton: Data, telefonPub: Data, macPub: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: telefonPub + macPub, using: SymmetricKey(data: jeton)))
    }

    /// Sabit zamanli dogrulama (CryptoKit `isValidAuthenticationCode`).
    public static func dogrula(kanit: Data, jeton: Data, telefonPub: Data, macPub: Data) -> Bool {
        guard kanit.count == 32 else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(kanit, authenticating: telefonPub + macPub, using: SymmetricKey(data: jeton))
    }

    /// base64url, dolgusuz.
    public static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// base64url (dolgulu ya da dolgusuz) cozer.
    public static func base64urlCoz(_ s: String) -> Data? {
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_=".contains($0)) }) else { return nil }
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b = b.replacingOccurrences(of: "=", with: "")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    public static func rastgeleJeton() -> Data {
        var g = SystemRandomNumberGenerator()
        return Data((0..<jetonUzunlugu).map { _ in UInt8.random(in: 0...255, using: &g) })
    }
}

/// QR icerigi: `nabiz://esles?v=1&id=..&ad=..&pk=..&t=..&h=host:port,host:port`.
public struct EslesQRDavet: Equatable, Sendable {
    public var id: String
    public var ad: String
    public var pk: Data      // Mac kalici P-256 acik anahtar, 65 bayt X9.63
    public var jeton: Data   // 16 bayt
    public var hostlar: [String]

    public init(id: String, ad: String, pk: Data, jeton: Data, hostlar: [String]) {
        self.id = id; self.ad = ad; self.pk = pk; self.jeton = jeton; self.hostlar = hostlar
    }

    /// Degerler UTF-8 yuzde kodlanir; yalniz RFC 3986 ayrilmamis karakterler (`A-Z a-z 0-9 - . _ ~`) duz kalir.
    private static let duz = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private static func kodla(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: duz) ?? "" }

    public var url: String {
        let h = hostlar.map(Self.kodla).joined(separator: ",")
        return "nabiz://esles?v=1&id=\(Self.kodla(id))&ad=\(Self.kodla(ad))&pk=\(EslesQR.base64url(pk))&t=\(EslesQR.base64url(jeton))&h=\(h)"
    }

    /// Gecersiz (sema, surum, uzunluklar, bos host listesi) ise nil.
    public static func coz(_ metin: String) -> EslesQRDavet? {
        let on = "nabiz://esles?"
        guard metin.lowercased().hasPrefix(on) else { return nil }
        var alan: [String: String] = [:]
        for parca in metin.dropFirst(on.count).split(separator: "&") {
            let kv = parca.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, let k = String(kv[0]).removingPercentEncoding else { return nil }
            alan[k] = String(kv[1])   // h icin virgulle bolmeden once cozulmez
        }
        guard alan["v"] == "1",
              let id = alan["id"]?.removingPercentEncoding, !id.isEmpty,
              let ad = alan["ad"]?.removingPercentEncoding,
              let pk = alan["pk"].flatMap(EslesQR.base64urlCoz), pk.count == 65, pk.first == 0x04,
              let t = alan["t"].flatMap(EslesQR.base64urlCoz), t.count == EslesQR.jetonUzunlugu,
              let hHam = alan["h"] else { return nil }
        let hostlar = hHam.split(separator: ",").compactMap { String($0).removingPercentEncoding }.filter { !$0.isEmpty }
        guard !hostlar.isEmpty else { return nil }
        return EslesQRDavet(id: id, ad: ad, pk: pk, jeton: t, hostlar: hostlar)
    }
}

/// Mac: yalniz bellekte tutulan tek kullanimlik jetonlar. QR yenilenince eski jeton kendi suresi dolana dek gecerli kalir
/// (ekran yenilendigi an okutulan QR bosa cikmasin). Basarili eslesme tum jetonlari siler.
public struct EslesJetonDeposu: Sendable {
    private var jetonlar: [(jeton: Data, bitis: Date)] = []

    public init() {}

    /// Yeni jeton uretir ve kaydeder.
    public mutating func yeni(simdi: Date = Date(), jeton: Data = EslesQR.rastgeleJeton()) -> Data {
        temizle(simdi)
        jetonlar.append((jeton, simdi.addingTimeInterval(EslesQR.gecerlilikSn)))
        return jeton
    }

    /// Suresi icinde en az bir jeton var mi (QR ekrani acik sayilir).
    public func acik(simdi: Date = Date()) -> Bool { jetonlar.contains { $0.bitis > simdi } }

    /// Kanit gecerli bir jetonla dogrulanirsa tum jetonlar tuketilir ve true doner. Yanlis kanit jetonu yakmaz.
    public mutating func tuket(kanit: Data, telefonPub: Data, macPub: Data, simdi: Date = Date()) -> Bool {
        temizle(simdi)
        let tutan = jetonlar.contains { EslesQR.dogrula(kanit: kanit, jeton: $0.jeton, telefonPub: telefonPub, macPub: macPub) }
        if tutan { jetonlar = [] }
        return tutan
    }

    public mutating func hepsiniSil() { jetonlar = [] }

    private mutating func temizle(_ simdi: Date) { jetonlar.removeAll { $0.bitis <= simdi } }
}
