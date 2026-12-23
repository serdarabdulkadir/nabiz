import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// Quick Share sinirlari: bellek tavani, onay oncesi dosya, boyut uyusmazligi, zaman asimi, ayristirma tasmalari.

/// Sunucu oturumunu suren istemci benzetimi (UKEY2 + D2D). Tek is parcacigi.
private final class QSIstemci: @unchecked Sendable {
    var gonderilen: [Data] = []
    var son: QSEnd?
    var teklif: QSOffer?
    var bitenDosyalar: [URL] = []
    var oturum: QSSession!
    private var tampon = QSFrameBuffer()
    private var ctx: QSD2DContext?

    init() {
        let cb = QSSessionCallbacks(
            send: { [unowned self] d in gonderilen.append(d) },
            offer: { [unowned self] o in teklif = o },
            progress: { _ in },
            fileDone: { [unowned self] u in bitenDosyalar.append(u) },
            text: { _, _ in },
            end: { [unowned self] e in son = e })
        oturum = QSSession(sessionId: "testoturum1", callbacks: cb)
    }

    private func cerceveler() -> [Data] {
        var out: [Data] = []
        for d in gonderilen { tampon.append(d); while let f = try? tampon.next() { out.append(f) } }
        gonderilen = []
        return out
    }

    /// UKEY2'yi ve baglanti yanitini bitirir; sifreli kanal hazir.
    func baglan() throws {
        oturum.receive(QSFrameBuffer.frame(QSOfflineFrame.connectionRequest(endpointId: "ABCD", endpointInfo: Data([0]))))
        let key = P256.KeyAgreement.PrivateKey()
        let pub = key.publicKey.rawRepresentation
        var fd = QSWriter()
        fd.bytes(1, QSGenericPublicKey.encode(x: Data([0]) + pub.prefix(32), y: Data([0]) + pub.suffix(32)))
        let finish = QSUkey2Message(type: 4, data: fd.data).encoded()
        var ci = QSClientInit()
        ci.version = 1; ci.random = QSRandom.bytes(32)
        ci.commitments = [(100, Data(SHA512.hash(data: finish)))]
        ci.nextProtocol = qsNextProtocol
        let clientInit = QSUkey2Message(type: 2, data: ci.encoded()).encoded()
        oturum.receive(QSFrameBuffer.frame(clientInit))
        let serverInit = try #require(cerceveler().first)
        oturum.receive(QSFrameBuffer.frame(finish))
        let si = try QSServerInit.parse(QSUkey2Message.parse(serverInit).data)
        let xy = try #require(try QSGenericPublicKey.decode(si.publicKey))
        let spub = try P256.KeyAgreement.PublicKey(rawRepresentation: #require(QSUkey2Server.coordinate(xy.x)) + #require(QSUkey2Server.coordinate(xy.y)))
        let shared = try key.sharedSecretFromKeyAgreement(with: spub).withUnsafeBytes { Data($0) }
        let r = QSUkey2Server.derive(sharedX: shared, clientInit: clientInit, serverInit: serverInit)
        ctx = QSD2DContext(encodeKey: r.decodeKey, decodeKey: r.encodeKey)
        _ = cerceveler()
        oturum.receive(QSFrameBuffer.frame(QSOfflineFrame.connectionResponseAccept()))
        _ = cerceveler()
    }

    func yolla(_ offline: Data) throws {
        oturum.receive(QSFrameBuffer.frame(try #require(ctx).encode(offline)))
    }

    func bytesPayload(id: Int64, govde: Data, last: Bool = true, offset: Int64 = 0, toplam: Int64? = nil) throws {
        let h = QSPayloadHeader(id: id, type: 1, totalSize: toplam ?? Int64(govde.count))
        try yolla(QSOfflineFrame.payloadData(h, QSPayloadChunk(flags: last ? 1 : 0, offset: offset, body: govde)))
    }

    func paylasim(_ frame: Data, id: Int64) throws { try bytesPayload(id: id, govde: frame) }

    /// Eslesme + tanitim; teklif gelir (onay bekler).
    func tanitimaKadar(dosyalar: [QSFileMeta]) throws {
        try baglan()
        try paylasim(QSShareFrame.pairedKeyEncryption(signedData: QSRandom.bytes(72), secretIdHash: QSRandom.bytes(6)), id: 9001)
        try paylasim(QSShareFrame.pairedKeyResult(status: 3), id: 9002)
        try paylasim(QSShareFrame.introduction(files: dosyalar, texts: []), id: 9003)
    }

    func dosyaParcasi(id: Int64, toplam: Int64, offset: Int64, bayt: Int, last: Bool) throws {
        let h = QSPayloadHeader(id: id, type: 2, totalSize: toplam)
        try yolla(QSOfflineFrame.payloadData(h, QSPayloadChunk(flags: last ? 1 : 0, offset: offset, body: Data(repeating: 7, count: bayt))))
    }
}

private func gecici() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("qs-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

private func kapandi(_ e: QSEnd?) -> Bool { if case .failed = e { true } else { false } }

@Test func onayOncesiDosyaPayloadiOturumuKapatir() throws {
    let c = QSIstemci()
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a.bin", payloadId: 11, size: 100, mimeType: "x/y")])
    #expect(c.teklif != nil)
    try c.dosyaParcasi(id: 11, toplam: 100, offset: 0, bayt: 10, last: false)
    #expect(kapandi(c.son))
}

@Test func tanitimdaOlmayanDosyaPayloadiReddedilir() throws {
    let c = QSIstemci()
    try c.baglan()
    try c.dosyaParcasi(id: 77, toplam: 10, offset: 0, bayt: 10, last: true)
    #expect(kapandi(c.son))
}

@Test func headerBoyutuMetaylaUyusmazsaYarimDosyaSilinir() throws {
    let c = QSIstemci(), dir = gecici()
    defer { try? FileManager.default.removeItem(at: dir) }
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a.bin", payloadId: 11, size: 100, mimeType: "x/y")])
    c.oturum.decide(accept: true, destination: dir)
    try c.dosyaParcasi(id: 11, toplam: 100, offset: 0, bayt: 10, last: false)
    #expect(c.son == nil)
    #expect(!((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty)   // yarim dosya var
    try c.dosyaParcasi(id: 11, toplam: 5_000_000, offset: 10, bayt: 10, last: false)
    #expect(kapandi(c.son))
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty)
}

@Test func metaBoyutunuAsanDosyaKapanirVeSilinir() throws {
    let c = QSIstemci(), dir = gecici()
    defer { try? FileManager.default.removeItem(at: dir) }
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a.bin", payloadId: 11, size: 100, mimeType: "x/y")])
    c.oturum.decide(accept: true, destination: dir)
    try c.dosyaParcasi(id: 11, toplam: 100, offset: 0, bayt: 60, last: false)
    try c.dosyaParcasi(id: 11, toplam: 100, offset: 60, bayt: 60, last: false)   // 120 > 100
    #expect(kapandi(c.son))
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty)
}

@Test func ayniAraligiTekrarlayarToplamiAsmakKapatir() throws {
    let c = QSIstemci(), dir = gecici()
    defer { try? FileManager.default.removeItem(at: dir) }
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a", payloadId: 11, size: 50, mimeType: "x/y"),
                                   QSFileMeta(name: "b", payloadId: 12, size: 50, mimeType: "x/y")])
    c.oturum.decide(accept: true, destination: dir)
    try c.dosyaParcasi(id: 11, toplam: 50, offset: 0, bayt: 50, last: false)
    #expect(c.son == nil)
    try c.dosyaParcasi(id: 11, toplam: 50, offset: 0, bayt: 50, last: false)   // ayni aralik tekrar: yazici reddeder / toplam asilir
    #expect(kapandi(c.son))
}

@Test func negatifOfsetVeNegatifBoyutReddedilir() throws {
    let c = QSIstemci(), dir = gecici()
    defer { try? FileManager.default.removeItem(at: dir) }
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a", payloadId: 11, size: 100, mimeType: "x/y")])
    c.oturum.decide(accept: true, destination: dir)
    try c.dosyaParcasi(id: 11, toplam: 100, offset: -5, bayt: 10, last: false)
    #expect(kapandi(c.son))

    let n = QSIstemci()
    try n.tanitimaKadar(dosyalar: [QSFileMeta(name: "a", payloadId: 11, size: -1, mimeType: "x/y")])
    #expect(kapandi(n.son) && n.teklif == nil)
}

@Test func bildirilenBoyutlarinToplamiTasarsaCokmezVeReddedilir() throws {
    let c = QSIstemci()
    try c.tanitimaKadar(dosyalar: [QSFileMeta(name: "a", payloadId: 11, size: Int64.max, mimeType: "x/y"),
                                   QSFileMeta(name: "b", payloadId: 12, size: Int64.max, mimeType: "x/y")])
    #expect(kapandi(c.son) && c.teklif == nil)
    let o = QSOffer(senderName: "x", pin: "1", files: [QSFileMeta(name: "a", payloadId: 1, size: Int64.max, mimeType: ""),
                                                      QSFileMeta(name: "b", payloadId: 2, size: 5, mimeType: "")], texts: [])
    #expect(o.total == Int64.max)
}

@Test func esZamanliBytesPayloadSayisiSekizleSinirli() throws {
    let c = QSIstemci()
    try c.baglan()
    for i in 0..<8 { try c.bytesPayload(id: Int64(100 + i), govde: Data(count: 10), last: false, toplam: 100) }
    #expect(c.son == nil)
    try c.bytesPayload(id: 200, govde: Data(count: 10), last: false, toplam: 100)
    #expect(kapandi(c.son))
}

@Test func bytesTamponToplami32MBAsilamaz() throws {
    let c = QSIstemci()
    try c.baglan()
    let mb = Data(count: 1 << 20)
    for i in 0..<16 { try c.bytesPayload(id: 1, govde: mb, last: false, offset: Int64(i) << 20, toplam: 16 << 20) }
    for i in 0..<16 { try c.bytesPayload(id: 2, govde: mb, last: false, offset: Int64(i) << 20, toplam: 16 << 20) }
    #expect(c.son == nil)   // tam 32 MB: sinirda
    try c.bytesPayload(id: 3, govde: Data(count: 1), last: false, toplam: 10)
    #expect(kapandi(c.son))
}

@Test func elSikismaZamanAsimiSifreliKanalKurulmamisOturumuKapatir() throws {
    let a = QSIstemci()
    a.oturum.handshakeTimedOut()
    #expect(kapandi(a.son))
    let b = QSIstemci()
    try b.baglan()
    b.oturum.handshakeTimedOut()   // kanal kurulu: etkisiz
    #expect(b.son == nil)
}

@Test func ipBasinaTekElSikisma() {
    #expect(QSElSikismaKapisi.izinli(ip: "10.0.0.5", elSikismadakiler: ["10.0.0.6"]))
    #expect(!QSElSikismaKapisi.izinli(ip: "10.0.0.5", elSikismadakiler: ["10.0.0.6", "10.0.0.5"]))
}

@Test func ayristirmaDevVeBozukGirdilerdeCokmez() throws {
    #expect(QSRandom.bytes(0).isEmpty && QSRandom.bytes(16).count == 16)
    // Dev uzunluk: 5 MB tavanini asan cerceve basligi
    var fb = QSFrameBuffer()
    fb.append(Data([0xFF, 0xFF, 0xFF, 0xFF]))
    #expect(throws: (any Error).self) { _ = try fb.next() }
    var fb2 = QSFrameBuffer()
    fb2.append(Data([0x7F, 0xFF, 0xFF, 0xFF, 1]))
    #expect(throws: (any Error).self) { _ = try fb2.next() }
    // Protobuf: uzunluk alani veriden buyuk / sonsuz varint / bilinmeyen tel turu
    #expect(throws: (any Error).self) { _ = try QSReader.fields(Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F, 1])) }
    #expect(throws: (any Error).self) { _ = try QSReader.fields(Data([0x08] + [UInt8](repeating: 0xFF, count: 12))) }
    #expect(throws: (any Error).self) { _ = try QSReader.fields(Data([0x0B])) }
    #expect(throws: (any Error).self) { _ = try QSReader.fields(Data([0x09, 1, 2])) }
    // Rastgele cop: ayristirici atar ya da dondurur, coker degil
    for _ in 0..<500 {
        let junk = QSRandom.bytes(Int.random(in: 0...64))
        _ = try? QSOfflineFrame.parse(junk)
        _ = try? QSShareFrame.parse(junk)
        _ = try? QSUkey2Message.parse(junk)
    }
}
