import Testing
import Foundation
@testable import NabizCore

// docs/protokol.md bolum 24: QR eslesme. Vektor: docs/fixtures/vectors.json `eslesQr`.

private func vektor() throws -> [String: Any] {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/vectors.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    return try #require(root["eslesQr"] as? [String: Any])
}

private func unhex(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

private func helloOf(_ name: String, _ platform: String) -> PeerHello {
    PeerHello(ad: name, surum: "1", cihazId: name, platform: platform)
}

/// Bellek ici cift uc; Mac olaylarina uygulama gibi tepki verir (QR kanitini depoyla dogrular).
private struct QRCift {
    var mac: PeerSession
    var phone: PeerSession
    var macEvents: [PeerSessionEvent] = []
    var phoneEvents: [PeerSessionEvent] = []
    var depo: EslesJetonDeposu
    let macKey: Data

    init(macId: PeerIdentity, phoneId: PeerIdentity, depo: EslesJetonDeposu, qrJeton: Data?, qrPk: Data?,
         macPin: Data? = nil, qrKabul: Bool = true) {
        mac = PeerSession(role: .mac, identity: macId, hello: helloOf("Mac", "mac"), pinnedPeerKey: macPin, qrKabul: qrKabul)
        phone = PeerSession(role: .telefon, identity: phoneId, hello: helloOf("Pixel", "android"),
                            pinnedPeerKey: qrPk, qrJeton: qrJeton)
        self.depo = depo; macKey = macId.publicKey
    }

    mutating func pump(macOut: PeerSessionOutput = .init(), phoneOut: PeerSessionOutput = .init()) {
        var m = macOut, p = phoneOut
        macEvents += m.events; phoneEvents += p.events
        m.frames += tepki(m.events)
        while !m.frames.isEmpty || !p.frames.isEmpty {
            let toPhone = m.frames, toMac = p.frames
            m = .init(); p = .init()
            for f in toPhone { let o = phone.receive(f); p.frames += o.frames; phoneEvents += o.events }
            for f in toMac {
                let o = mac.receive(f); m.frames += o.frames; macEvents += o.events
                m.frames += tepki(o.events)
            }
        }
    }

    private mutating func tepki(_ events: [PeerSessionEvent]) -> [Data] {
        var frames: [Data] = []
        for e in events {
            if case .eslesQrKanit(let kanit, let peerKey) = e {
                let ok = depo.tuket(kanit: kanit, telefonPub: peerKey, macPub: macKey)
                let o = mac.confirmQR(accepted: ok)
                frames += o.frames; macEvents += o.events
            }
        }
        return frames
    }

    mutating func connect() { pump(macOut: mac.start(), phoneOut: phone.start()) }
}

private func sasVar(_ events: [PeerSessionEvent]) -> Bool {
    events.contains { if case .sasGerekli = $0 { true } else { false } }
}

@Test func eslesQrKanitVektoru() throws {
    let v = try vektor()
    let jeton = unhex(v["jeton"] as! String), mac = unhex(v["macPub"] as! String), tel = unhex(v["telefonPub"] as! String)
    let k = EslesQR.kanit(jeton: jeton, telefonPub: tel, macPub: mac)
    #expect(k == unhex(v["kanit"] as! String))
    #expect(EslesQR.base64url(k) == v["kanitB64url"] as? String)
    #expect(EslesQR.base64url(jeton) == v["jetonB64url"] as? String)
    #expect(EslesQR.dogrula(kanit: k, jeton: jeton, telefonPub: tel, macPub: mac))
    // Sira onemli: macPub || telefonPub kabul edilmez.
    #expect(!EslesQR.dogrula(kanit: k, jeton: jeton, telefonPub: mac, macPub: tel))
}

@Test func eslesQrURLKodlaVeCoz() throws {
    let v = try vektor()
    let alan = try #require(v["urlAlanlar"] as? [String: Any])
    let davet = EslesQRDavet(id: alan["id"] as! String, ad: alan["ad"] as! String,
                             pk: unhex(v["macPub"] as! String), jeton: unhex(v["jeton"] as! String),
                             hostlar: alan["h"] as! [String])
    #expect(davet.url == v["url"] as? String)
    #expect(EslesQRDavet.coz(davet.url) == davet)
    // Turkce ad ve ozel karakterler gidip gelir; '+' uretilmez.
    var tr = davet; tr.ad = "Ayşe'nin Mac'i + Ofis/1"
    #expect(!tr.url.contains("+"))
    #expect(EslesQRDavet.coz(tr.url) == tr)
    for bozuk in try #require(v["gecersizUrl"] as? [String]) {
        #expect(EslesQRDavet.coz(bozuk) == nil, "\(bozuk)")
    }
}

@Test func jetonTekKullanimlikVeSureli() {
    let mac = PeerIdentity().publicKey, tel = PeerIdentity().publicKey
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var depo = EslesJetonDeposu()
    let j = depo.yeni(simdi: t0)
    #expect(j.count == 16 && depo.acik(simdi: t0))
    let k = EslesQR.kanit(jeton: j, telefonPub: tel, macPub: mac)
    let r1 = depo.tuket(kanit: k, telefonPub: tel, macPub: mac, simdi: t0.addingTimeInterval(5))
    #expect(r1)
    let r2 = depo.tuket(kanit: k, telefonPub: tel, macPub: mac, simdi: t0.addingTimeInterval(6))   // ikinci kullanim
    #expect(!r2)
    #expect(!depo.acik(simdi: t0.addingTimeInterval(6)))

    let j2 = depo.yeni(simdi: t0)
    let k2 = EslesQR.kanit(jeton: j2, telefonPub: tel, macPub: mac)
    let r3 = depo.tuket(kanit: k2, telefonPub: tel, macPub: mac, simdi: t0.addingTimeInterval(600))   // suresi doldu
    #expect(!r3)
    #expect(!depo.acik(simdi: t0.addingTimeInterval(600)))
}

@Test func yanlisKanitReddedilirAmaJetonuYakmaz() {
    let mac = PeerIdentity().publicKey, tel = PeerIdentity().publicKey
    let t0 = Date()
    var depo = EslesJetonDeposu()
    let j = depo.yeni(simdi: t0)
    let yanlis = EslesQR.kanit(jeton: Data(repeating: 7, count: 16), telefonPub: tel, macPub: mac)
    let r4 = depo.tuket(kanit: yanlis, telefonPub: tel, macPub: mac, simdi: t0)
    #expect(!r4)
    let r5 = depo.tuket(kanit: Data([1, 2, 3]), telefonPub: tel, macPub: mac, simdi: t0)
    #expect(!r5)
    // Baska telefon anahtariyla uretilmis kanit da tutmaz.
    let baska = EslesQR.kanit(jeton: j, telefonPub: PeerIdentity().publicKey, macPub: mac)
    let r6 = depo.tuket(kanit: baska, telefonPub: tel, macPub: mac, simdi: t0)
    #expect(!r6)
    let r7 = depo.tuket(kanit: EslesQR.kanit(jeton: j, telefonPub: tel, macPub: mac), telefonPub: tel, macPub: mac, simdi: t0)
    #expect(r7)
}

@Test func yenilenenQrdaEskiJetonSuresiIcindeGecerli() {
    let mac = PeerIdentity().publicKey, tel = PeerIdentity().publicKey
    let t0 = Date()
    var depo = EslesJetonDeposu()
    let eski = depo.yeni(simdi: t0)
    _ = depo.yeni(simdi: t0.addingTimeInterval(590))
    let r = depo.tuket(kanit: EslesQR.kanit(jeton: eski, telefonPub: tel, macPub: mac), telefonPub: tel, macPub: mac,
                       simdi: t0.addingTimeInterval(595))
    #expect(r)
}

@Test func qrIleSASsizEslesme() throws {
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var depo = EslesJetonDeposu()
    let jeton = depo.yeni()
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: depo, qrJeton: jeton, qrPk: macId.publicKey)
    cift.connect()
    #expect(cift.mac.state == .kurulu && cift.phone.state == .kurulu)
    #expect(!sasVar(cift.phoneEvents))
    #expect(cift.macEvents.contains { if case .kuruldu(let k, "Pixel") = $0 { k == phoneId.publicKey } else { false } })
    #expect(cift.phoneEvents.contains(.mesaj(PeerEnvelope(.hello(helloOf("Mac", "mac"))))))
    #expect(cift.macEvents.contains(.mesaj(PeerEnvelope(.hello(helloOf("Pixel", "android"))))))
    #expect(!cift.depo.acik())   // jeton tuketildi
    // Kurulu oturumda mesaj akar.
    var out = PeerSessionOutput(); out.frames = [try cift.mac.send(PeerEnvelope(.ping, id: 3))]
    cift.phoneEvents = []
    cift.pump(macOut: out)
    #expect(cift.phoneEvents == [.mesaj(PeerEnvelope(.ping, id: 3))])
}

@Test func qrYanlisJetonEslesRed() {
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var depo = EslesJetonDeposu()
    _ = depo.yeni()
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: depo, qrJeton: Data(repeating: 9, count: 16), qrPk: macId.publicKey)
    cift.connect()
    #expect(cift.mac.state == .kapali && cift.phone.state == .kapali)
    #expect(cift.macEvents.contains(.kapandi(.eslesReddedildi)))
    #expect(cift.phoneEvents.contains(.kapandi(.eslesReddedildi)))
    #expect(cift.depo.acik())   // yanlis kanit jetonu yakmadi
}

@Test func qrBaskaMacinAnahtariKapatir() {
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var depo = EslesJetonDeposu()
    let jeton = depo.yeni()
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: depo, qrJeton: jeton, qrPk: PeerIdentity().publicKey)
    cift.connect()
    #expect(cift.phoneEvents.contains(.kapandi(.anahtarUyusmuyor)))
}

@Test func qrEkraniAcikkenYeniTelefonEskininYeriniAlir() {
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var depo = EslesJetonDeposu()
    let jeton = depo.yeni()
    let eskiPin = PeerIdentity().publicKey
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: depo, qrJeton: jeton, qrPk: macId.publicKey, macPin: eskiPin)
    cift.connect()
    #expect(cift.mac.state == .kurulu)
    #expect(cift.macEvents.contains { if case .kuruldu(let k, _) = $0 { k == phoneId.publicKey } else { false } })
}

@Test func qrEkraniKapaliykenBaskaAnahtarEskisiGibiReddedilir() {
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var depo = EslesJetonDeposu()
    let jeton = depo.yeni()
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: depo, qrJeton: jeton, qrPk: macId.publicKey,
                      macPin: PeerIdentity().publicKey, qrKabul: false)
    cift.connect()
    #expect(cift.macEvents.contains(.kapandi(.anahtarUyusmuyor)))
}

@Test func pinliMacAnahtariUyusmazkenQRsizTelefonSASAlamaz() {
    // QR ekrani acik, eski pin var, telefon QR'siz (SAS) gelir: SAS gosterilmez, ilk mesaj esles.qr degilse kapanir.
    let macId = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: macId, hello: helloOf("Mac", "mac"),
                          pinnedPeerKey: PeerIdentity().publicKey, qrKabul: true)
    var phone = PeerSession(role: .telefon, identity: PeerIdentity(), hello: helloOf("Pixel", "android"))
    _ = mac.start()
    var macEv: [PeerSessionEvent] = []
    var toMac = phone.start().frames
    while !toMac.isEmpty {
        var toPhone: [Data] = []
        for f in toMac { let o = mac.receive(f); toPhone += o.frames; macEv += o.events }
        toMac = []
        for f in toPhone { toMac += phone.receive(f).frames }
    }
    #expect(!sasVar(macEv) && mac.state == .sasBekliyor)
    let sonuc = mac.confirmSAS(accepted: true)
    #expect(sonuc.events.contains(.kapandi(.yanlisDurum)))
}

@Test func qrAcikkenPinsizSASYedekYoluCalisir() {
    // Telefon QR'siz (eski surum / "QR yok mu?"): Mac qrKabul acik olsa da SAS akisi bozulmaz.
    let macId = PeerIdentity(), phoneId = PeerIdentity()
    var cift = QRCift(macId: macId, phoneId: phoneId, depo: EslesJetonDeposu(), qrJeton: nil, qrPk: nil)
    cift.connect()
    #expect(sasVar(cift.macEvents) && sasVar(cift.phoneEvents))
    cift.pump(macOut: cift.mac.confirmSAS(accepted: true))
    cift.pump(phoneOut: cift.phone.confirmSAS(accepted: true))
    #expect(cift.mac.state == .kurulu && cift.phone.state == .kurulu)
}

@Test func eslesMesajlariKodlanir() throws {
    let env = PeerEnvelope(.eslesQr(kanit: "abc_-"))
    let again = try PeerCodec.decode(try PeerCodec.encode(env))
    #expect(again == env)
    #expect(String(decoding: try PeerCodec.encode(PeerEnvelope(.eslesTamam)), as: UTF8.self) == #"{"t":"esles.tamam"}"#)
}
