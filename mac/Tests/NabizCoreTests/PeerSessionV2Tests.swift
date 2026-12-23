import Testing
import Foundation
@testable import NabizCore

// docs/protokol.md bolum 25: taahhutlu ilk eslesme (el sikisma v2). Vektor: docs/fixtures/vectors.json `sasV2`.

private func helloOf(_ name: String, _ platform: String) -> PeerHello {
    PeerHello(ad: name, surum: "1", cihazId: name, platform: platform)
}

private func cerceve(_ json: String) -> Data { try! PeerFrame.encode(Data(json.utf8)) }

private func json(_ frame: Data) -> [String: Any] {
    let govde = frame.dropFirst(4)
    return (try? JSONSerialization.jsonObject(with: Data(govde)) as? [String: Any]) ?? [:]
}

private func b64(_ d: Data) -> String { d.base64EncodedString() }

private func sasVar(_ e: [PeerSessionEvent]) -> Bool {
    e.contains { if case .sasGerekli = $0 { true } else { false } }
}

private func kapanis(_ e: [PeerSessionEvent]) -> PeerSessionError? {
    for x in e { if case .kapandi(let k) = x { return k } }
    return nil
}

private func hsV2(pub: Data, taahhut: Data) -> String {
    #"{"t":"hs","v":2,"rol":"telefon","pub":"\#(b64(pub))","taahhut":"\#(b64(taahhut))","ad":"X"}"#
}

private func macOturumu(pin: Data? = nil, qrKabul: Bool = false) -> PeerSession {
    var m = PeerSession(role: .mac, identity: PeerIdentity(), hello: helloOf("Mac", "mac"), pinnedPeerKey: pin, qrKabul: qrKabul)
    _ = m.start()
    return m
}

@Test func v2BasariliAkisMacHsiTelefondanOnceYollamaz() throws {
    var mac = PeerSession(role: .mac, identity: PeerIdentity(), hello: helloOf("Mac", "mac"))
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: helloOf("Pixel", "android"))
    #expect(mac.start().frames.isEmpty)   // Mac kendiliginden hs yollamaz
    let p0 = phone.start()
    let hs = json(p0.frames[0])
    #expect(hs["v"] as? Int == 2 && hs["nonce"] == nil && (hs["taahhut"] as? String).flatMap { Data(base64Encoded: $0) }?.count == 32)

    let m1 = mac.receive(p0.frames[0])
    #expect(m1.events.isEmpty && mac.state == .elSikismaBekliyor)   // hs.ac gelmeden anahtar / kod yok
    let macHs = json(m1.frames[0])
    #expect(macHs["v"] as? Int == 2 && macHs["nonce"] != nil && macHs["taahhut"] == nil)

    let p1 = phone.receive(m1.frames[0])
    #expect(json(p1.frames[0])["t"] as? String == "hs.ac")
    let m2 = mac.receive(p1.frames[0])
    #expect(sasVar(p1.events) && sasVar(m2.events))
    guard case .sasGerekli(let mc, _) = m2.events[0], case .sasGerekli(let pc, _) = p1.events[0] else { Issue.record("kod yok"); return }
    #expect(mc == pc)
    _ = mac.confirmSAS(accepted: true)
    _ = phone.confirmSAS(accepted: true)
    #expect(mac.state == .kurulu && phone.state == .kurulu)
}

@Test func v2YanlisTaahhutKodGostermeden_Kapatir() throws {
    var mac = macOturumu()
    let pub = PeerIdentity().publicKey
    let sozVerilen = PeerCrypto.taahhut(telefonPub: pub, telefonNonce: PeerCrypto.randomNonce())
    _ = mac.receive(cerceve(hsV2(pub: pub, taahhut: sozVerilen)))
    let o = mac.receive(cerceve(#"{"t":"hs.ac","nonce":"\#(b64(PeerCrypto.randomNonce()))"}"#))
    #expect(kapanis(o.events) == .taahhutUyusmuyor)
    #expect(!sasVar(o.events) && mac.state == .kapali)
}

@Test func v2DogruNonceKabulEdilir() throws {
    var mac = macOturumu()
    let pub = PeerIdentity().publicKey, n = PeerCrypto.randomNonce()
    _ = mac.receive(cerceve(hsV2(pub: pub, taahhut: PeerCrypto.taahhut(telefonPub: pub, telefonNonce: n))))
    let o = mac.receive(cerceve(#"{"t":"hs.ac","nonce":"\#(b64(n))"}"#))
    #expect(sasVar(o.events) && mac.state == .sasBekliyor)
}

@Test func pinsizTelefondanPesinNonceliV1KodAkisiBaslatmaz() throws {
    var mac = macOturumu()
    let hs = #"{"t":"hs","v":1,"rol":"telefon","pub":"\#(b64(PeerIdentity().publicKey))","nonce":"\#(b64(PeerCrypto.randomNonce()))","ad":"X"}"#
    let o = mac.receive(cerceve(hs))
    #expect(!sasVar(o.events) && o.events.contains(.taahhutsuzTelefon))
    #expect(mac.state == .sasBekliyor)
    #expect(kapanis(mac.confirmSAS(accepted: true).events) == .yanlisDurum)   // kod onayi yolu kapali
    // QR ekrani aciksa uyari yok (QR telefon v1 ile gelir), yine de kod yok.
    var qr = macOturumu(qrKabul: true)
    let o2 = qr.receive(cerceve(hs))
    #expect(!sasVar(o2.events) && !o2.events.contains(.taahhutsuzTelefon))
}

@Test func pinliOturumV1CalismayaDevamEder() throws {
    let mi = PeerIdentity(), pi = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: mi, hello: helloOf("Mac", "mac"), pinnedPeerKey: pi.publicKey)
    var phone = PeerSession(role: .telefon, identity: pi, hello: helloOf("Pixel", "android"), pinnedPeerKey: mi.publicKey)
    _ = mac.start()
    let p0 = phone.start()
    #expect(json(p0.frames[0])["v"] as? Int == 1 && json(p0.frames[0])["nonce"] != nil && json(p0.frames[0])["taahhut"] == nil)
    let m1 = mac.receive(p0.frames[0])
    #expect(json(m1.frames[0])["v"] as? Int == 1)
    _ = phone.receive(m1.frames[0])
    #expect(mac.state == .kurulu && phone.state == .kurulu)
}

@Test func v2TelefonV1YanitiniSurumDusurmeSayipReddeder() throws {
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: helloOf("Pixel", "android"))
    _ = phone.start()
    let macHs = #"{"t":"hs","v":1,"rol":"mac","pub":"\#(b64(PeerIdentity().publicKey))","nonce":"\#(b64(PeerCrypto.randomNonce()))","ad":"M"}"#
    let o = phone.receive(cerceve(macHs))
    #expect(kapanis(o.events) == .surumDusurme && phone.state == .kapali)
    #expect(o.frames.isEmpty && !sasVar(o.events))
    #expect(PeerSessionError.surumDusurme.surumMetni != nil)
}

@Test func ikinciHsHsAcVeKarisikAlanlarReddedilir() throws {
    let pub = PeerIdentity().publicKey, n = PeerCrypto.randomNonce()
    let t = PeerCrypto.taahhut(telefonPub: pub, telefonNonce: n)
    // Ikinci hs
    var a = macOturumu()
    _ = a.receive(cerceve(hsV2(pub: pub, taahhut: t)))
    #expect(kapanis(a.receive(cerceve(hsV2(pub: pub, taahhut: t))).events) == .gecersizElSikisma)
    // hs'ten once hs.ac
    var b = macOturumu()
    #expect(kapanis(b.receive(cerceve(#"{"t":"hs.ac","nonce":"\#(b64(n))"}"#)).events) == .gecersizElSikisma)
    // Ikinci hs.ac
    var c = macOturumu()
    _ = c.receive(cerceve(hsV2(pub: pub, taahhut: t)))
    _ = c.receive(cerceve(#"{"t":"hs.ac","nonce":"\#(b64(n))"}"#))
    #expect(c.state == .sasBekliyor)
    #expect(kapanis(c.receive(cerceve(#"{"t":"hs.ac","nonce":"\#(b64(n))"}"#)).events) != nil && c.state == .kapali)
    // Hem nonce hem taahhut
    var d = macOturumu()
    let karma = #"{"t":"hs","v":2,"rol":"telefon","pub":"\#(b64(pub))","nonce":"\#(b64(n))","taahhut":"\#(b64(t))","ad":"X"}"#
    #expect(kapanis(d.receive(cerceve(karma)).events) == .gecersizElSikisma)
    // v2 olup taahhutsuz (nonce'lu) hs
    var e = macOturumu()
    let nonceli = #"{"t":"hs","v":2,"rol":"telefon","pub":"\#(b64(pub))","nonce":"\#(b64(n))","ad":"X"}"#
    #expect(kapanis(e.receive(cerceve(nonceli)).events) == .gecersizElSikisma)
    // Kisa taahhut
    var f = macOturumu()
    #expect(kapanis(f.receive(cerceve(hsV2(pub: pub, taahhut: Data(t.prefix(8))))).events) == .gecersizElSikisma)
}

@Test func sasV2SabitVektoru() throws {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/vectors.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let v = try #require(root["sasV2"] as? [String: String])
    func unhex(_ s: String) -> Data {
        var d = Data(); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return d
    }
    let t = PeerCrypto.taahhut(telefonPub: unhex(v["telefonPub"]!), telefonNonce: unhex(v["telefonNonce"]!))
    #expect(t.map { String(format: "%02x", $0) }.joined() == v["taahhut"])
    #expect(PeerCrypto.sabitZamanliEsit(t, unhex(v["taahhut"]!)))
    #expect(!PeerCrypto.sabitZamanliEsit(t, Data(t.dropLast())))
}
