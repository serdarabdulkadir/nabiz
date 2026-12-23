import XCTest
import CryptoKit
@testable import NabizCore

final class QuickShareTests: XCTestCase {
    private func b(_ v: [Int]) -> Data { Data(v.map { UInt8(bitPattern: Int8($0)) }) }

    func testServiceType() {
        XCTAssertEqual(QSAdvert.serviceType, "_FC9F5ED42C8A._tcp")
    }

    func testSecureMessageSalt() {
        // crypto_ops.cc kSalt sabiti = SHA256("SecureMessage")
        XCTAssertEqual(QSKDF.secureMessageSalt.prefix(4), Data([0xbf, 0x9d, 0x2a, 0x53]))
    }

    /// google/ukey2 SecureMessageSimpleTestVectorTest.testHmacAndAesSameKeys (Apache-2.0).
    func testSecureMessageVectorHmacAesSameKey() throws {
        let key = b([-89, 105, 62, -41, -75, 78, 70, 110, -62, -58, -80, -81, -99, -62, 39, 38, 37,
                     -7, -112, -83, 81, 23, 125, -72, -100, 103, -34, -23, -68, 21, -46, -104])
        let vector = b([10, 91, 10, 55, 8, 1, 16, 2, 26, 3, 0, 0, 1, 34, 3, -1, -1,
                        0, 42, 16, -110, 48, 67, 67, -31, 24, -42, 13, -44, -109, 6, 113, 34, -70,
                        121, 6, 50, 19, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22,
                        23, 24, 25, 26, 27, 28, 56, 5, 18, 32, -44, -102, -16, 123, 113, -75, 88,
                        -33, 118, 25, 60, -65, 109, 26, -70, -123, 58, -114, 126, 8, 106, -28, 65, -38,
                        -4, 68, -78, -91, 49, -13, 22, -122, 18, 32, 20, -120, -113, -76, 85, -35, -53,
                        37, -18, 66, -38, 32, 10, 30, 89, 112, -39, -27, 24, 93, -36, -100, -127, -79,
                        94, -7, -19, -41, -47, -29, 1, 12])
        let (header, body) = try QSSecureMessage.verifyDecrypt(vector, key: key, associatedData: b([11, 22, 33, 44, 55]))
        XCTAssertEqual(body, b([0, 99, 1, 98, 2, 97, 3, 96, 4, 95, 5, 94, 6, 93, 7, 92, 8, 91, 9, 90]))
        XCTAssertEqual(header.publicMetadata, Data((10...28).map { UInt8($0) }))
        XCTAssertEqual(header.verificationKeyId, b([0, 0, 1]))
        XCTAssertThrowsError(try QSSecureMessage.verifyDecrypt(vector, key: key))   // ek veri olmadan imza tutmaz
    }

    func testFrameBufferRoundTrip() throws {
        var fb = QSFrameBuffer()
        let a = Data([1, 2, 3]), c = Data(repeating: 7, count: 300)
        let wire = QSFrameBuffer.frame(a) + QSFrameBuffer.frame(c)
        fb.append(wire.prefix(5))
        XCTAssertNil(try fb.next())
        fb.append(wire.dropFirst(5))
        XCTAssertEqual(try fb.next(), a)
        XCTAssertEqual(try fb.next(), c)
        XCTAssertNil(try fb.next())
        XCTAssertEqual(Array(QSFrameBuffer.frame(c).prefix(4)), [0, 0, 1, 44])
    }

    func testOfflineFrameRoundTrip() throws {
        let info = QSAdvert.endpointInfo(deviceName: "Pixel 8", deviceType: 1)
        XCTAssertEqual(QSAdvert.deviceName(fromEndpointInfo: info), "Pixel 8")
        let req = QSOfflineFrame.connectionRequest(endpointId: "AB12", endpointInfo: info)
        XCTAssertEqual(try QSOfflineFrame.parse(req), .connectionRequest(endpointId: "AB12", endpointInfo: info, keepAliveIntervalMillis: 0))
        XCTAssertEqual(try QSOfflineFrame.parse(QSOfflineFrame.connectionResponseAccept()), .connectionResponse(accept: true))
        XCTAssertEqual(try QSOfflineFrame.parse(QSOfflineFrame.keepAlive(ack: true, seq: 9)), .keepAlive(ack: true, seq: 9))
        let h = QSPayloadHeader(id: -5, type: 2, totalSize: 10)
        let ch = QSPayloadChunk(flags: 1, offset: 10, body: Data())
        XCTAssertEqual(try QSOfflineFrame.parse(QSOfflineFrame.payloadData(h, ch)),
                       .payload(packetType: 1, header: h, chunk: ch, controlEvent: nil))
    }

    func testServiceNameLayout() {
        let name = QSAdvert.serviceName(endpointId: "WXYZ")
        var s = name.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        let d = [UInt8](Data(base64Encoded: s)!)
        XCTAssertEqual(d.count, 10)
        XCTAssertEqual(d[0], 0x23)
        XCTAssertEqual(String(decoding: d[1..<5], as: UTF8.self), "WXYZ")
        XCTAssertEqual(Array(d[5..<8]), Array(SHA256.hash(data: Data("NearbySharing".utf8)).prefix(3)))
    }

    func testPinDerivation() {
        XCTAssertEqual(QSPin.fourDigits(Data([1])), "0001")
        XCTAssertEqual(QSPin.fourDigits(Data([0xFF])), "0001")     // Java isaretli bayt: -1
        XCTAssertEqual(QSPin.fourDigits(Data([1, 1])), "0032")     // 1 + 1*31
        XCTAssertEqual(QSPin.fourDigits(Data([0, 0, 2])), String(format: "%04d", (2 * 961) % 9973))
    }

    /// Istemci rolunu (ukey2_handshake.cc ForInitiator) testte kurup sunucuyla tam el sikisma.
    func testUkey2HandshakeAndD2DRoundTrip() throws {
        let clientKey = P256.KeyAgreement.PrivateKey()
        let pub = clientKey.publicKey.rawRepresentation
        let finishedData: Data = {
            var w = QSWriter()
            w.bytes(1, QSGenericPublicKey.encode(x: Data([0]) + pub.prefix(32), y: Data([0]) + pub.suffix(32)))
            return w.data
        }()
        let clientFinish = QSUkey2Message(type: 4, data: finishedData).encoded()
        var ci = QSClientInit()
        ci.version = 1
        ci.random = QSRandom.bytes(32)
        ci.commitments = [(100, Data(SHA512.hash(data: clientFinish)))]
        ci.nextProtocol = qsNextProtocol
        let clientInit = QSUkey2Message(type: 2, data: ci.encoded()).encoded()

        let server = QSUkey2Server()
        let serverInit = try server.handleClientInit(clientInit)
        let r = try server.handleClientFinish(clientFinish)

        // Istemci tarafi turetme
        let si = try QSServerInit.parse(QSUkey2Message.parse(serverInit).data)
        let xy = try XCTUnwrap(try QSGenericPublicKey.decode(si.publicKey))
        let spub = try P256.KeyAgreement.PublicKey(rawRepresentation: QSUkey2Server.coordinate(xy.x)! + QSUkey2Server.coordinate(xy.y)!)
        let shared = try clientKey.sharedSecretFromKeyAgreement(with: spub).withUnsafeBytes { Data($0) }
        let c = QSUkey2Server.derive(sharedX: shared, clientInit: clientInit, serverInit: serverInit)
        XCTAssertEqual(c.authString, r.authString)
        XCTAssertEqual(r.authString.count, 32)
        // Istemcinin kodlama anahtari = "client" = sunucunun cozme anahtari
        XCTAssertEqual(c.decodeKey, r.decodeKey)

        let serverCtx = QSD2DContext(encodeKey: r.encodeKey, decodeKey: r.decodeKey)
        let clientCtx = QSD2DContext(encodeKey: r.decodeKey, decodeKey: r.encodeKey)
        let msg = Data("merhaba".utf8)
        XCTAssertEqual(try serverCtx.decode(clientCtx.encode(msg)), msg)
        XCTAssertEqual(try clientCtx.decode(serverCtx.encode(msg)), msg)
        let second = try clientCtx.encode(Data([1]))
        _ = try clientCtx.encode(Data([2]))
        XCTAssertEqual(try serverCtx.decode(second), Data([1]))

        // Taahhut tutmazsa reddedilir
        let other = QSUkey2Server()
        _ = try other.handleClientInit(clientInit)
        XCTAssertThrowsError(try other.handleClientFinish(QSUkey2Message(type: 4, data: Data([10, 0])).encoded()))
    }

    func testUkey2RejectsWrongNextProtocol() {
        var ci = QSClientInit()
        ci.version = 1
        ci.random = Data(count: 32)
        ci.commitments = [(100, Data([1]))]
        ci.nextProtocol = "OTHER"
        let raw = QSUkey2Message(type: 2, data: ci.encoded()).encoded()
        XCTAssertThrowsError(try QSUkey2Server().handleClientInit(raw)) { e in
            guard case QSCryptoError.alert = e else { return XCTFail("alert bekleniyordu") }
        }
    }

    func testShareFrames() throws {
        let f = QSFileMeta(name: "a.jpg", payloadId: 42, size: 3, mimeType: "image/jpeg")
        let t = QSTextMeta(kind: 2, title: "x", payloadId: 7, size: 5)
        XCTAssertEqual(try QSShareFrame.parse(QSShareFrame.introduction(files: [f], texts: [t])),
                       .introduction(files: [f], texts: [t], unsupported: 0))
        XCTAssertEqual(try QSShareFrame.parse(QSShareFrame.response(status: 1)), .response(status: 1))
        XCTAssertEqual(try QSShareFrame.parse(QSShareFrame.pairedKeyResult(status: 3)), .pairedKeyResult(status: 3))
        XCTAssertEqual(try QSShareFrame.parse(QSShareFrame.cancel()), .cancel)
    }
}
