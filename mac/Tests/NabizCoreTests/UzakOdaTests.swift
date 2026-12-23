import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// docs/protokol.md bolum 17: oda kimligi vektoru, sanal baglanti yonlendirme, kapatma, sahte rolede uctan uca hs + hello.

private func unhex(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

private func vektor(file: String = #filePath) throws -> [String: Any] {
    var url = URL(fileURLWithPath: file)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let data = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/vectors.json"))
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    return try #require(root["uzakOda"] as? [String: Any])
}

@Test func odaKimligiVektoruTutar() throws {
    let v = try vektor()
    let m = try PeerIdentity(rawPrivateKey: unhex(v["macPriv"] as! String))
    let p = try PeerIdentity(rawPrivateKey: unhex(v["phonePriv"] as! String))
    #expect(Data(SHA256.hash(data: Data("nabiz/uzak-oda/v1".utf8))) == unhex(v["salt"] as! String))
    #expect(m.publicKey + p.publicKey == unhex(v["info"] as! String))
    let mac = try UzakOdaKimlik.macTarafi(kimlik: m, telefonPub: p.publicKey)
    #expect(mac.odaId == v["odaId"] as? String)
    #expect(mac.hostToken == v["hostToken"] as? String)
    #expect(mac.odaId.count == 24)
    // Telefon tarafi ayni sonucu turetir (ECDH simetrik, info rol sirasina gore sabit).
    let phone = try UzakOdaKimlik.turet(ozel: p, karsiPub: m.publicKey, macPub: m.publicKey, telefonPub: p.publicKey)
    #expect(phone.odaId == mac.odaId && phone.hostToken == mac.hostToken)
    // Baska bir telefonla farkli oda.
    let diger = try UzakOdaKimlik.macTarafi(kimlik: m, telefonPub: PeerIdentity().publicKey)
    #expect(diger.odaId != mac.odaId)
}

private final class Yakala {
    var cikan: [(hedef: UInt32, yuk: Data)] = []
    var yeni: [(UzakAkis, UzakTur)] = []
    var yukler: [UInt32: [Data]] = [:]
    var kapanan: [UInt32] = []

    func hub() -> UzakOdaHub {
        let h = UzakOdaHub()
        h.gonder = { [self] d, tamam in
            let (no, yuk) = BulutOdaRole.misafirCercevesiCoz(d)!   // ayni 4 bayt onek bicimi
            cikan.append((no, yuk)); tamam?(true)
        }
        h.onYeni = { [self] a, t in
            yeni.append((a, t))
            a.onYuk = { [self] y in yukler[a.no, default: []].append(y) }
            a.onKapandi = { [self] in kapanan.append(a.no) }
        }
        return h
    }
}

private func misafir(_ no: UInt32, _ yuk: Data) -> Data { BulutOdaKripto.be32(no) + yuk }
private let hsJSON = Data(#"{"t":"hs","v":1,"rol":"telefon","pub":"AA==","nonce":"AA==","ad":"X"}"#.utf8)
private let aktarJSON = Data(#"{"t":"aktar.baglan","aid":"a1"}"#.utf8)

@Test func ilkMesajaGoreYonlendirir() {
    let y = Yakala(); let h = y.hub()
    h.ikili(misafir(1, hsJSON))
    h.ikili(misafir(2, aktarJSON))
    h.ikili(misafir(3, Data(#"{"t":"baska"}"#.utf8)))   // taninmayan: yok say
    h.ikili(misafir(4, Data([0x00, 0x01, 0x02])))       // JSON degil: yok say
    h.ikili(misafir(5, Data()))                         // bos yuk
    #expect(y.yeni.map { $0.1 } == [.nabiz, .aktar])
    #expect(y.yeni.map { $0.0.no } == [1, 2])
    #expect(y.yukler[1] == [hsJSON] && y.yukler[2] == [aktarJSON])   // ilk mesaj akisa da verilir
    #expect(h.akisSayisi == 2)
    // Sonraki mesajlar mevcut akisa gider, yeniden siniflandirilmaz.
    let sifreli = Data([0, 0, 0, 0, 0, 0, 0, 1]) + Data(repeating: 7, count: 20)
    h.ikili(misafir(1, sifreli))
    #expect(y.yukler[1]?.last == sifreli)
    #expect(y.yeni.count == 2)
}

@Test func kapatmaMesajiHedefliIkiBayt() {
    let y = Yakala(); let h = y.hub()
    h.ikili(misafir(7, hsJSON))
    y.yeni[0].0.kapat()
    #expect(y.cikan.count == 1)
    #expect(y.cikan[0].hedef == 7 && y.cikan[0].yuk == Data([0xFF, 0x00]))
    #expect(h.akisSayisi == 0)
    y.yeni[0].0.kapat()   // tekrar: etkisiz
    #expect(y.cikan.count == 1)
    #expect(y.kapanan.isEmpty)   // kendi kapattigimizda onKapandi cagrilmaz
}

@Test func ayrildiAkisiKapatirKatilimTekrariEskiyiDusurur() {
    let y = Yakala(); let h = y.hub()
    h.ikili(misafir(1, hsJSON)); h.ikili(misafir(2, aktarJSON)); h.ikili(misafir(3, hsJSON))
    h.metin(#"{"t":"ayrildi","no":2}"#)
    #expect(y.kapanan == [2] && h.akisSayisi == 2)
    #expect(y.yeni[1].0.acik == false)
    #expect(y.cikan.isEmpty)   // misafir ayrildi: kapatma mesaji gonderilmez
    h.metin(#"{"t":"katildi","no":3}"#)   // no yeniden kullanildi: eski akis dusurulur
    #expect(y.kapanan == [2, 3])
    h.metin("pong"); h.metin(#"{"t":"host-var"}"#)   // kontrol, etkisiz
    h.ikili(misafir(1, Data([0, 0, 1])))
    h.koptu()
    #expect(y.kapanan == [2, 3, 1] && h.akisSayisi == 0)
}

/// Mac tarafi: PeerServer'daki sanal baglanti kopruyle birebir ayni sarma (yuk <-> uzunluk onekli cerceve).
private final class MacUcu {
    var oturum: PeerSession
    let akis: UzakAkis
    var olaylar: [PeerSessionEvent] = []
    init(akis: UzakAkis, oturum: PeerSession) {
        self.akis = akis; self.oturum = oturum
        yaz(self.oturum.start())
        akis.onYuk = { [self] yuk in
            let o = self.oturum.receive(try! PeerFrame.encode(yuk))
            yaz(o)
        }
    }
    func yaz(_ o: PeerSessionOutput) {
        for f in o.frames { akis.gonder(Data(f.dropFirst(4))) }
        olaylar += o.events
    }
}

@Test func sahteRoledeUcTanUcaElSikismaVeHello() throws {
    let mi = PeerIdentity(), pi = PeerIdentity()
    let k = try UzakOdaKimlik.macTarafi(kimlik: mi, telefonPub: pi.publicKey)
    #expect(!k.odaId.isEmpty)
    let hello: (String, String) -> PeerHello = { PeerHello(ad: $0, surum: "1", cihazId: $0, platform: $1) }

    var macUcu: MacUcu?
    var telefon = PeerSession(role: .telefon, identity: pi, hello: hello("Pixel", "android"), pinnedPeerKey: mi.publicKey)
    var telefonaGiden: [Data] = []      // rolenin misafire ilettigi yukler
    var telefonOlaylari: [PeerSessionEvent] = []

    let hub = UzakOdaHub()
    hub.gonder = { d, _ in telefonaGiden.append(Data(d.dropFirst(4))) }   // ilk 4 bayt hedef no
    hub.onYeni = { akis, tur in
        #expect(tur == .nabiz)
        macUcu = MacUcu(akis: akis, oturum: PeerSession(role: .mac, identity: mi, hello: hello("Mac", "mac"), pinnedPeerKey: pi.publicKey))
    }

    // Misafir (telefon) cerceveleri: uzunluk oneki atilir, misafir no eklenir; tersi yonde onek eklenir.
    func misafirdenRoleye(_ o: PeerSessionOutput) {
        telefonOlaylari += o.events
        for f in o.frames { hub.ikili(misafir(9, Data(f.dropFirst(4)))) }
    }
    func roledenMisafire() {
        while !telefonaGiden.isEmpty {
            let yuk = telefonaGiden.removeFirst()
            misafirdenRoleye(telefon.receive(try! PeerFrame.encode(yuk)))
        }
    }
    misafirdenRoleye(telefon.start())
    roledenMisafire()

    let mac = try #require(macUcu)
    #expect(telefon.state == .kurulu && mac.oturum.state == .kurulu)
    #expect(mac.olaylar.contains { if case .kuruldu(let key, _) = $0 { return key == pi.publicKey } else { return false } })
    #expect(telefonOlaylari.contains { if case .kuruldu(let key, _) = $0 { return key == mi.publicKey } else { return false } })
    // Sifreli ping de uctan uca gider ve hello alinmistir.
    var m = mac.oturum
    let ping = try m.send(PeerEnvelope(.ping, id: 3))
    hub.gonder?(BulutOdaRole.hostCercevesi(hedef: 9, yuk: Data(ping.dropFirst(4))), nil)
    roledenMisafire()
    #expect(telefonOlaylari.contains { if case .mesaj(let e) = $0 { return e.message == .ping } else { return false } })
}

@Test func yanlisAnahtarliMisafirOturumuKapanir() throws {
    let mi = PeerIdentity(), pi = PeerIdentity(), yabanci = PeerIdentity()
    let h = PeerHello(ad: "x", surum: "1", cihazId: "x", platform: "mac")
    var mac = PeerSession(role: .mac, identity: mi, hello: h, pinnedPeerKey: pi.publicKey)
    var kotu = PeerSession(role: .telefon, identity: yabanci, hello: PeerHello(ad: "y", surum: "1", cihazId: "y", platform: "android"))
    _ = mac.start()
    let hs = kotu.start().frames[0].dropFirst(4)
    let o = mac.receive(try PeerFrame.encode(Data(hs)))
    #expect(o.events == [.kapandi(.anahtarUyusmuyor)])
}
