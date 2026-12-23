import Foundation
import CryptoKit

// Quick Share duyurusu (Wi-Fi LAN / mDNS) ve cerceveleme.
// Kaynak (Apache-2.0, google/nearby): connections/implementation/mediums/utils.cc (GenerateServiceType),
// connections/implementation/wifi_lan_service_info.cc (servis adi), sharing/advertisement.cc (endpoint info),
// connections/implementation/base_endpoint_channel.cc (4 bayt buyuk sonlu uzunluk + govde).

public enum QSAdvert {
    /// nearby_connections_manager_impl.cc kServiceId
    public static let serviceId = "NearbySharing"

    /// "_" + SHA256(serviceId) ilk 6 bayt hex (buyuk harf) + "._tcp" = "_FC9F5ED42C8A._tcp".
    public static var serviceType: String {
        let h = SHA256.hash(data: Data(serviceId.utf8)).prefix(6).map { String(format: "%02X", $0) }.joined()
        return "_\(h)._tcp"
    }

    /// Rastgele 4 karakterli endpoint kimligi.
    public static func randomEndpointId() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<4).map { _ in (alphabet.randomElement() ?? "A") })
    }

    /// WifiLanServiceInfo: [surum(1)<<5 | PCP P2P_POINT_TO_POINT(3)] + endpoint_id(4) + SHA256(serviceId)[0..3]
    /// + uwb adres boyu (0) + ek alan (WebRTC baglanilamaz = 0); web-guvenli base64, dolgusuz.
    public static func serviceName(endpointId: String) -> String {
        var b = Data([0x23])
        b.append(Data(endpointId.utf8.prefix(4)))
        b.append(Data(SHA256.hash(data: Data(serviceId.utf8)).prefix(3)))
        b.append(contentsOf: [0x00, 0x00])
        return webSafeBase64(b)
    }

    /// Advertisement::ToEndpointInfo: [surum 0 | adi var (bit4 = 0) | cihaz turu << 1] + tuz(2) + sifreli
    /// meta anahtar ozeti(14) + ad boyu(1) + ad. Sertifikamiz yok: tuz ve anahtar rastgeledir ("Herkes" gorunurlugu).
    /// Cihaz turu: ShareTargetType kLaptop = 3. En cok 131 bayt (kMaxEndpointInfoLength).
    public static func endpointInfo(deviceName: String, deviceType: Int = 3, random: Data = QSRandom.bytes(16)) -> Data {
        var d = Data([UInt8((deviceType & 0b111) << 1)])
        d.append(random.prefix(16))
        var name = deviceName
        while name.utf8.count > 131 - 18 { name.removeLast() }
        if name.isEmpty { name = "Mac" }
        d.append(UInt8(name.utf8.count))
        d.append(Data(name.utf8))
        return d
    }

    /// Gonderenin endpoint info'sundan cihaz adi (Advertisement::FromEndpointInfo); yoksa nil.
    public static func deviceName(fromEndpointInfo info: Data) -> String? {
        let b = [UInt8](info)
        guard b.count >= 17 else { return nil }
        let hasName = (b[0] >> 4) & 1 == 0
        guard hasName, b.count > 17 else { return nil }
        let n = Int(b[17])
        guard n > 0, b.count >= 18 + n else { return nil }
        let s = String(decoding: b[18..<(18 + n)], as: UTF8.self)
        return s.isEmpty ? nil : s
    }

    public static func webSafeBase64(_ d: Data) -> String {
        d.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// 4 bayt buyuk sonlu uzunluk onekli cerceveler.
public struct QSFrameBuffer {
    /// base_endpoint_channel max_allowed_read_bytes ust siniri icin makul tavan.
    public static let maxFrame = 5 * 1024 * 1024
    private var buf = Data()
    /// Okunmus (tuketilmis) bayt sayisi; tampon her cercevede bastan kaydirilmaz, okunan kisim toplu atilir.
    private var pos = 0
    public init() {}

    public static func frame(_ body: Data) -> Data {
        var d = Data(capacity: body.count + 4)
        let n = UInt32(body.count)
        d.append(contentsOf: [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)])
        d.append(body)
        return d
    }

    public mutating func append(_ d: Data) {
        if pos > 0, pos == buf.count { buf = Data(); pos = 0 }                       // hepsi okunmus: kopyasiz sifirla
        else if pos >= 1 << 20 { buf = Data(buf[(buf.startIndex + pos)...]); pos = 0 }  // okunan kismi toplu at
        buf.append(d)
    }

    /// Tamamlanan bir sonraki cerceve; yoksa nil. Gecersiz uzunlukta hata.
    public mutating func next() throws -> Data? {
        guard buf.count - pos >= 4 else { return nil }
        let s = buf.startIndex + pos
        let n = Int(buf[s]) << 24 | Int(buf[s + 1]) << 16 | Int(buf[s + 2]) << 8 | Int(buf[s + 3])
        guard n >= 0, n <= Self.maxFrame else { throw QSWireError.truncated }
        guard buf.count - pos >= 4 + n else { return nil }
        let body = Data(buf[(s + 4)..<(s + 4 + n)])
        pos += 4 + n
        return body
    }
}
