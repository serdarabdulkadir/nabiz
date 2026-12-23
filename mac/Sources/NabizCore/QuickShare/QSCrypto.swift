import Foundation
import CryptoKit
import CommonCrypto
import Security

// Quick Share sifreleme: UKEY2 (sunucu / yanitlayan rolu, P256_SHA512), D2D baglanti baglami
// (SecureMessage: HMAC-SHA256 + AES-256-CBC), dogrulama PIN'i.
// Kaynak (Apache-2.0): google/ukey2 src/main/cpp/src/securegcm/ukey2_handshake.cc, d2d_crypto_ops.cc,
// d2d_connection_context_v1.cc; src/securemessage/src/securemessage/crypto_ops.cc, secure_message_builder.cc;
// google/nearby sharing/share_session.cc (TokenToFourDigitString). Belirtim: docs/protokol.md bolum 20.

public enum QSCryptoError: Error, Equatable {
    case badMessage(String)
    case alert(Data)          // karsiya gonderilecek Ukey2Alert ile basarisiz
    case badSignature
    case badSequence
    case crypto
}

public enum QSKDF {
    /// CryptoOps::Hkdf: HMAC-SHA256 extract + tek blok expand (32 bayt). CryptoKit HKDF 32 baytta aynidir.
    public static func hkdf(_ ikm: Data, salt: Data, info: Data) -> Data {
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt, info: info, outputByteCount: 32)
        return k.withUnsafeBytes { Data($0) }
    }

    /// crypto_ops.cc CryptoOps::kSalt = SHA256("SecureMessage").
    public static let secureMessageSalt = Data(SHA256.hash(data: Data("SecureMessage".utf8)))

    /// d2d_crypto_ops.cc D2DCryptoOps::kSalt.
    public static let d2dSalt = Data([
        0x82, 0xAA, 0x55, 0xA0, 0xD3, 0x97, 0xF8, 0x83, 0x46, 0xCA, 0x1C,
        0xEE, 0x8D, 0x39, 0x09, 0xB9, 0x5F, 0x13, 0xFA, 0x7D, 0xEB, 0x1D,
        0x4A, 0xB3, 0x83, 0x76, 0xB8, 0x25, 0x6D, 0xA8, 0x55, 0x10])

    /// ukey2_handshake.cc: kUkey2HkdfSalt / kUkey2VerificationStringSalt. Dogrulama tuzu kaynakta
    /// sizeof() ile sondaki NUL dahil verilir; HMAC anahtari blok boyuna sifirla doldurulduğu icin sonuc aynidir.
    public static let ukey2NextSalt = Data("UKEY2 v1 next".utf8)
    public static let ukey2AuthSalt = Data("UKEY2 v1 auth".utf8) + Data([0])

    /// D2DCryptoOps::DeriveNewKeyForPurpose
    public static func d2dKey(master: Data, purpose: String) -> Data {
        hkdf(master, salt: d2dSalt, info: Data(purpose.utf8))
    }

    /// CryptoOps::DeriveAes256KeyFor (amac "ENC:2" / "SIG:1").
    public static func secureMessageKey(_ key: Data, purpose: String) -> Data {
        hkdf(key, salt: secureMessageSalt, info: Data(purpose.utf8))
    }
}

// MARK: UKEY2 sunucu

/// El sikisma ciktisi.
public struct QSUkey2Result: Sendable {
    /// GetVerificationString(32): ham dogrulama baytlari; PIN bundan turetilir.
    public let authString: Data
    /// D2D: biz sunucuyuz, kodlama anahtari "server", cozme anahtari "client".
    public let encodeKey: Data
    public let decodeKey: Data
}

public final class QSUkey2Server {
    private let privateKey: P256.KeyAgreement.PrivateKey
    private var clientInitRaw = Data()
    private var serverInitRaw = Data()
    private var commitment = Data()

    public init(privateKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey()) {
        self.privateKey = privateKey
    }

    /// ClientInit'i dogrular, ServerInit (Ukey2Message) dondurur. Hata: `.alert(...)` karsiya yollanir.
    public func handleClientInit(_ raw: Data, random: Data? = nil) throws -> Data {
        guard let msg = try? QSUkey2Message.parse(raw), msg.type == QSUkey2Type.clientInit.rawValue else {
            throw QSCryptoError.alert(QSUkey2Alert.badMessage.message("Expected, but did not find ClientInit message type."))
        }
        guard !msg.data.isEmpty, let ci = try? QSClientInit.parse(msg.data) else {
            throw QSCryptoError.alert(QSUkey2Alert.badMessageData.message("Can't parse message data into ClientInit."))
        }
        guard ci.version == 1 else { throw QSCryptoError.alert(QSUkey2Alert.badVersion.message("ClientInit version mismatch.")) }
        guard ci.random?.count == 32 else { throw QSCryptoError.alert(QSUkey2Alert.badRandom.message("ClientInit has incorrect nonce length.")) }
        guard let c = ci.commitments.last(where: { $0.cipher == qsCipherP256Sha512 }), !c.commitment.isEmpty else {
            throw QSCryptoError.alert(QSUkey2Alert.badHandshakeCipher.message("No acceptable commitments found"))
        }
        guard ci.nextProtocol == qsNextProtocol else {
            throw QSCryptoError.alert(QSUkey2Alert.badNextProtocol.message("Incorrect next protocol."))
        }
        commitment = c.commitment
        clientInitRaw = raw
        let pub = privateKey.publicKey.rawRepresentation   // x || y, 64 bayt
        let x = Data([0]) + pub.prefix(32)
        let y = Data([0]) + pub.suffix(32)
        let si = QSServerInit(version: 1, random: random ?? QSRandom.bytes(32), cipher: qsCipherP256Sha512,
                              publicKey: QSGenericPublicKey.encode(x: x, y: y))
        serverInitRaw = QSUkey2Message(type: QSUkey2Type.serverInit.rawValue, data: si.encoded()).encoded()
        return serverInitRaw
    }

    /// ClientFinished: taahhut SHA-512(ham mesaj) ile karsilastirilir, ECDH + anahtar turetme.
    public func handleClientFinish(_ raw: Data) throws -> QSUkey2Result {
        guard let msg = try? QSUkey2Message.parse(raw), msg.type == QSUkey2Type.clientFinish.rawValue else {
            throw QSCryptoError.badMessage("CLIENT_FINISH bekleniyordu")
        }
        guard Data(SHA512.hash(data: raw)) == commitment else { throw QSCryptoError.badMessage("taahhut uyusmuyor") }
        guard let f = try? QSReader.fields(msg.data), let pkb = f.last(1)?.bytes,
              let xy = try? QSGenericPublicKey.decode(pkb),
              let x = Self.coordinate(xy.x), let y = Self.coordinate(xy.y),
              let peer = try? P256.KeyAgreement.PublicKey(rawRepresentation: x + y) else {
            throw QSCryptoError.badMessage("acik anahtar okunamadi")
        }
        guard let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peer) else { throw QSCryptoError.crypto }
        let secret = shared.withUnsafeBytes { Data($0) }   // ECDH x koordinati (32 bayt)
        return Self.derive(sharedX: secret, clientInit: clientInitRaw, serverInit: serverInitRaw)
    }

    /// KeyAgreementSha256 + GetVerificationString + ToConnectionContext.
    public static func derive(sharedX: Data, clientInit: Data, serverInit: Data) -> QSUkey2Result {
        let derived = Data(SHA256.hash(data: sharedX))
        let info = clientInit + serverInit
        let auth = QSKDF.hkdf(derived, salt: QSKDF.ukey2AuthSalt, info: info)
        let next = QSKDF.hkdf(derived, salt: QSKDF.ukey2NextSalt, info: info)
        let client = QSKDF.d2dKey(master: next, purpose: "client")
        let server = QSKDF.d2dKey(master: next, purpose: "server")
        return QSUkey2Result(authString: auth, encodeKey: server, decodeKey: client)
    }

    /// Ikiye tumleyen buyuk sonlu koordinat (1...33 bayt; 33 ise ilk bayt 0) -> 32 bayt.
    static func coordinate(_ d: Data) -> Data? {
        guard !d.isEmpty, d.count <= 33, !(d.count == 33 && d.first != 0) else { return nil }
        var b = Data(d.drop { $0 == 0 })
        guard b.count <= 32 else { return nil }
        b = Data(repeating: 0, count: 32 - b.count) + b
        return b
    }
}

// MARK: SecureMessage (HMAC_SHA256 imza + AES_256_CBC, ayni anahtar)

public enum QSSecureMessage {
    static let sigPurpose = "SIG:1"
    static let encPurpose = "ENC:2"

    /// SecureMessageBuilder::BuildSignCryptedMessage (imza ve sifre anahtari ayni: etiket yok).
    public static func signcrypt(_ body: Data, key: Data, publicMetadata: Data, iv: Data = QSRandom.bytes(16)) throws -> Data {
        let encKey = QSKDF.secureMessageKey(key, purpose: encPurpose)
        let sigKey = QSKDF.secureMessageKey(key, purpose: sigPurpose)
        let header = QSHeader(signatureScheme: 1, encryptionScheme: 2, iv: iv, publicMetadata: publicMetadata)
        guard let cipher = QSAES.cbc(encrypt: true, key: encKey, iv: iv, body) else { throw QSCryptoError.crypto }
        var hb = QSWriter()
        hb.bytes(1, header.encoded())
        hb.bytes(2, cipher)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: hb.data, using: SymmetricKey(data: sigKey)))
        var sm = QSWriter()
        sm.bytes(1, hb.data)
        sm.bytes(2, mac)
        return sm.data
    }

    /// RawSecureMessageParser::ParseSignCryptedMessage: once imza (header_and_body || associated_data), sonra cozme.
    public static func verifyDecrypt(_ raw: Data, key: Data, associatedData: Data = Data()) throws -> (header: QSHeader, body: Data) {
        guard let f = try? QSReader.fields(raw), let hbBytes = f.last(1)?.bytes, let sig = f.last(2)?.bytes else {
            throw QSCryptoError.badMessage("SecureMessage okunamadi")
        }
        let sigKey = QSKDF.secureMessageKey(key, purpose: sigPurpose)
        guard HMAC<SHA256>.isValidAuthenticationCode(sig, authenticating: hbBytes + associatedData,
                                                      using: SymmetricKey(data: sigKey)) else {
            throw QSCryptoError.badSignature
        }
        guard let hb = try? QSReader.fields(hbBytes), let hBytes = hb.last(1)?.bytes, let cipher = hb.last(2)?.bytes,
              let header = try? QSHeader.parse(hBytes) else { throw QSCryptoError.badMessage("HeaderAndBody okunamadi") }
        guard header.signatureScheme == 1, header.encryptionScheme == 2, let iv = header.iv, iv.count == 16 else {
            throw QSCryptoError.badMessage("desteklenmeyen sema")
        }
        guard header.associatedDataLength == associatedData.count else { throw QSCryptoError.badMessage("ek veri boyu") }
        let encKey = QSKDF.secureMessageKey(key, purpose: encPurpose)
        guard let body = QSAES.cbc(encrypt: false, key: encKey, iv: iv, cipher) else { throw QSCryptoError.crypto }
        return (header, body)
    }
}

enum QSAES {
    /// AES-256-CBC, PKCS#7 dolgu (OpenSSL EVP varsayilani).
    static func cbc(encrypt: Bool, key: Data, iv: Data, _ input: Data) -> Data? {
        guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else { return nil }
        var out = Data(count: input.count + kCCBlockSizeAES128)
        let outCap = out.count
        var moved = 0
        let status = out.withUnsafeMutableBytes { o in
            input.withUnsafeBytes { i in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress,
                                i.baseAddress, input.count, o.baseAddress, outCap, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        out.count = moved
        return out
    }
}

// MARK: D2D baglami

/// D2DConnectionContextV1: her mesaj DeviceToDeviceMessage { message, sequence_number } olarak,
/// GcmMetadata { type = DEVICE_TO_DEVICE_MESSAGE (13), version = 1 } ile imzalanip sifrelenir. Sira numarasi 1'den baslar.
public final class QSD2DContext {
    private let encodeKey: Data
    private let decodeKey: Data
    public private(set) var encodeSeq: Int32 = 0
    public private(set) var decodeSeq: Int32 = 0

    public init(encodeKey: Data, decodeKey: Data) {
        self.encodeKey = encodeKey
        self.decodeKey = decodeKey
    }

    static var gcmMetadata: Data {
        var w = QSWriter()
        w.int(1, 13)
        w.int(2, 1)
        return w.data
    }

    public func encode(_ payload: Data) throws -> Data {
        encodeSeq &+= 1
        var d2d = QSWriter()
        d2d.bytes(1, payload)
        d2d.int(2, Int64(encodeSeq))
        return try QSSecureMessage.signcrypt(d2d.data, key: encodeKey, publicMetadata: Self.gcmMetadata)
    }

    public func decode(_ raw: Data) throws -> Data {
        let (header, body) = try QSSecureMessage.verifyDecrypt(raw, key: decodeKey)
        guard let meta = header.publicMetadata, let m = try? QSReader.fields(meta),
              m.last(1)?.int == 13, (m.last(2)?.int ?? 0) == 1 else { throw QSCryptoError.badMessage("GcmMetadata") }
        guard let d = try? QSReader.fields(body) else { throw QSCryptoError.badMessage("D2D mesaji") }
        let seq = d.last(2)?.int32 ?? 0
        guard seq == decodeSeq &+ 1 else { throw QSCryptoError.badSequence }
        decodeSeq = seq
        return d.last(1)?.bytes ?? Data()
    }
}

// MARK: PIN ve rastgele

public enum QSPin {
    /// share_session.cc TokenToFourDigitString: Java isaretli bayt, mod 9973, taban 31, "%04d" mutlak deger.
    public static func fourDigits(_ token: Data) -> String {
        var hash = 0
        var multiplier = 1
        for byte in token {
            hash = (hash + Int(Int8(bitPattern: byte)) * multiplier) % 9973
            multiplier = (multiplier * 31) % 9973
        }
        return String(format: "%04d", abs(hash))
    }
}

public enum QSRandom {
    public static func bytes(_ n: Int) -> Data {
        guard n > 0 else { return Data() }
        var d = Data(count: n)
        let ok = d.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, n, base)
        }
        if ok != errSecSuccess { for i in 0..<n { d[i] = UInt8.random(in: 0...255) } }
        return d
    }
}
