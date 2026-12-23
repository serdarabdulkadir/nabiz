import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// Bulut oda (docs/protokol.md bolum 16). Vektor web/test/vektor.json ile ayni (sayfa kriptosu node'da uretti).
private enum V {
    static let k = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
    static let misafirOzel = "411ee424e8df9ad9bed5e2d262f2fcbe37164e7f27f871ecf1877a9fdc22f2de"
    static let hostOzel = "6a183eba6787e93fbf4ee3d9ab4925b92e0558d212d8bd2c9df156b2c4293544"
    static let misafirPub = "046c805a2a75dcd1a7d1300f13975852e773df4eca18cdca6795a5976239c17aabe8b5968d0180b72824a61bd9a88451225fc7d9ec1a75dca4d81112278e1eee43"
    static let hostPub = "041b3cc63eb1145e3a379a2d43a705ed6f7423d2a037124b6025de7616d29bd299db9b3d8311876a69aab1836529fac1f3cc802bd5c3eb7c500dba9b2c2bd3e4f4"
    static let misafirMac = "ac7f69ea06442d61a736d8044db9db41e287efd9d7d66a05cecfb186334928e1"
    static let hostMac = "5706520cf5fc4336ced18967d3091f64e09446b4c9b564005425a96889f8566d"
    static let okm = "f22455c8ba2bd5eb1e0c6552eaaaf7db106cce6db93046c7b92371df85ddbac75d794cb4d6fe0aeaf6f2327bbb78d5938893c5e01e3954e1dadcaa6df1443ffe"
    static let jsonIcerik = "017b2274223a2273656c616d222c227561223a2274657374227d"
    static let parcaIcerik = "020000000700000000000800000102030405"
    static let misafirPaket1 = "00000000000000010c5689aaba76a60564cd3815398dc6b0edbbf874c5532da312e180279b32864984524b62c95fcc45279e"
    static let hostPaket2 = "00000000000000025905d71643da256d63fbd972bc77d32153735bdee94348af702c74ef79c14bc73396"
}

private func hx(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

@Suite struct BulutOdaKriptoTests {
    @Test func vektorJSIleAyni() throws {
        let k = hx(V.k)
        let g = try P256.KeyAgreement.PrivateKey(rawRepresentation: hx(V.misafirOzel))
        let h = try P256.KeyAgreement.PrivateKey(rawRepresentation: hx(V.hostOzel))
        #expect(AktarHex.string(g.publicKey.x963Representation) == V.misafirPub)
        #expect(AktarHex.string(h.publicKey.x963Representation) == V.hostPub)
        let gp = g.publicKey.x963Representation, hp = h.publicKey.x963Representation
        #expect(AktarHex.string(BulutOdaKripto.misafirMac(k: k, pub: gp)) == V.misafirMac)
        #expect(BulutOdaKripto.misafirMacDogru(k: k, pub: gp, mac: hx(V.misafirMac)))
        #expect(!BulutOdaKripto.misafirMacDogru(k: Data(count: 32), pub: gp, mac: hx(V.misafirMac)))
        #expect(AktarHex.string(BulutOdaKripto.hostMac(k: k, misafirPub: gp, hostPub: hp)) == V.hostMac)
        let ag = try BulutOdaKripto.anahtar(ozel: g, karsi: hp, k: k)
        let ah = try BulutOdaKripto.anahtar(ozel: h, karsi: gp, k: k)
        #expect(AktarHex.string(ag.okm) == V.okm)
        #expect(ah.okm == ag.okm)

        let json = BulutOdaIcerik.json(Data(#"{"t":"selam","ua":"test"}"#.utf8))
        #expect(AktarHex.string(json.kodla) == V.jsonIcerik)
        let parca = BulutOdaIcerik.parca(fid: 7, ofset: 524_288, bayt: Data([1, 2, 3, 4, 5]))
        #expect(AktarHex.string(parca.kodla) == V.parcaIcerik)
        #expect(AktarHex.string(try BulutOdaKripto.muhurle(json.kodla, key: ag.gh, sayac: 1)) == V.misafirPaket1)
        #expect(AktarHex.string(try BulutOdaKripto.muhurle(parca.kodla, key: ag.hg, sayac: 2)) == V.hostPaket2)

        let acik = try BulutOdaKripto.ac(hx(V.hostPaket2), key: ah.hg, sonSayac: 0)
        #expect(acik.sayac == 2)
        #expect(BulutOdaIcerik.coz(acik.acik) == parca)
    }

    @Test func sayacReddiVeBozukPaket() throws {
        let key = SymmetricKey(data: hx(V.okm).prefix(32))
        let p = hx(V.misafirPaket1)
        #expect(try BulutOdaKripto.ac(p, key: key, sonSayac: 0).sayac == 1)
        #expect(throws: BulutOdaHata.tekrar) { try BulutOdaKripto.ac(p, key: key, sonSayac: 1) }
        #expect(throws: BulutOdaHata.tekrar) { try BulutOdaKripto.ac(p, key: key, sonSayac: 9) }
        var bozuk = p; bozuk[bozuk.count - 1] ^= 1
        #expect(throws: BulutOdaHata.gecersiz) { try BulutOdaKripto.ac(bozuk, key: key, sonSayac: 0) }
        // Sayac bayti degisirse AAD + nonce tutmaz.
        var sayac = p; sayac[7] = 3
        #expect(throws: BulutOdaHata.gecersiz) { try BulutOdaKripto.ac(sayac, key: key, sonSayac: 0) }
        #expect(throws: BulutOdaHata.gecersiz) { try BulutOdaKripto.ac(Data(count: 10), key: key, sonSayac: 0) }
        // Dilim (sifirdan baslamayan indeks) da acilir.
        let dilim = (Data([9, 9]) + p).dropFirst(2)
        #expect(try BulutOdaKripto.ac(dilim, key: key, sonSayac: 0).sayac == 1)
    }

    @Test func cerceveler() {
        let c = BulutOdaRole.hostCercevesi(hedef: 0x0102_0304, yuk: Data([9]))
        #expect(c == Data([1, 2, 3, 4, 9]))
        let m = BulutOdaRole.misafirCercevesiCoz((Data([7]) + Data([0, 0, 0, 5, 0xAA])).dropFirst())
        #expect(m?.no == 5)
        #expect(m?.yuk == Data([0xAA]))
        #expect(BulutOdaRole.misafirCercevesiCoz(Data([1, 2])) == nil)
        #expect(BulutOdaIcerik.coz(Data([2, 0, 0])) == nil)
        #expect(BulutOdaIcerik.coz(Data([3])) == nil)
        #expect(BulutOdaIcerik.coz(Data([2]) + Data(count: 12) + Data(count: BulutOdaSabit.parca + 1)) == nil)
    }

    @Test func adresler() {
        let k = Data(repeating: 0xFF, count: 32)
        let oda = BulutOdaLink.yeniOdaID()
        #expect(oda.count == 22)
        #expect(BulutOdaLink.yeniToken().count == 43)
        #expect(BulutOdaLink.sayfa(site: "https://nabiz.x.workers.dev/", oda: "o", k: k)
                == "https://nabiz.x.workers.dev/#o=o&k=" + Base64URL.encode(k))
        #expect(BulutOdaLink.hostWS(site: "https://a.dev", oda: "o")?.absoluteString == "wss://a.dev/ws/o?r=h")
        #expect(BulutOdaLink.hostWS(site: "http://localhost:8787", oda: "o")?.absoluteString == "ws://localhost:8787/ws/o?r=h")
        #expect(BulutOdaLink.hostWS(site: "ftp://a", oda: "o") == nil)
        #expect(BulutOdaLink.hostProtokol(token: "t") == "nabiz.t")
    }
}

// MARK: Hub uctan uca (sahte misafir)

private final class Kutu: @unchecked Sendable {
    private let lock = NSLock()
    private var olaylar: [BrowserEvent] = []
    private var giden: [Data] = []
    func olay(_ e: BrowserEvent) { lock.lock(); olaylar.append(e); lock.unlock() }
    func gonder(_ d: Data) { lock.lock(); giden.append(d); lock.unlock() }
    func al() -> [Data] { lock.lock(); defer { giden = []; lock.unlock() }; return giden }
    var tum: [BrowserEvent] { lock.lock(); defer { lock.unlock() }; return olaylar }
}

/// Sayfadaki misafirin Swift kopyasi: el sikisir, sifreli mesaj yollar / acar.
private struct SahteMisafir {
    let no: UInt32
    let k: Data
    let ozel = P256.KeyAgreement.PrivateKey()
    var a: BulutOdaAnahtar?
    var giden: UInt64 = 0
    var gelen: UInt64 = 0

    func merhaba() -> Data {
        let pub = ozel.publicKey.x963Representation
        let o = ["t": "merhaba", "pub": Base64URL.encode(pub), "mac": Base64URL.encode(BulutOdaKripto.misafirMac(k: k, pub: pub))]
        return cerceve(try! JSONSerialization.data(withJSONObject: o))
    }

    func cerceve(_ yuk: Data) -> Data { BulutOdaKripto.be32(no) + yuk }

    mutating func hostMerhaba(_ d: Data) throws {
        let (hedef, yuk) = BulutOdaRole.misafirCercevesiCoz(d)!
        #expect(hedef == no)
        let o = try JSONSerialization.jsonObject(with: yuk) as! [String: Any]
        let hp = Base64URL.decode(o["pub"] as! String)!
        let mac = Base64URL.decode(o["mac"] as! String)!
        #expect(mac == BulutOdaKripto.hostMac(k: k, misafirPub: ozel.publicKey.x963Representation, hostPub: hp))
        a = try BulutOdaKripto.anahtar(ozel: ozel, karsi: hp, k: k)
    }

    mutating func sifrele(_ ic: BulutOdaIcerik) -> Data {
        giden += 1
        return cerceve(try! BulutOdaKripto.muhurle(ic.kodla, key: a!.gh, sayac: giden))
    }

    mutating func json(_ o: [String: Any]) -> Data { sifrele(.json(try! JSONSerialization.data(withJSONObject: o))) }

    mutating func coz(_ d: Data) -> BulutOdaIcerik? {
        guard let (_, yuk) = BulutOdaRole.misafirCercevesiCoz(d), let r = try? BulutOdaKripto.ac(yuk, key: a!.hg, sonSayac: gelen) else { return nil }
        gelen = r.sayac
        return BulutOdaIcerik.coz(r.acik)
    }

    mutating func jsonlar(_ ds: [Data]) -> [[String: Any]] {
        ds.compactMap { d in
            if case .json(let j)? = coz(d) { return try? JSONSerialization.jsonObject(with: j) as? [String: Any] }
            return nil
        }
    }
}

@Suite struct BulutOdaHubTests {
    private func gecici() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bulut-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func tekrarPaketiOturumuDusurur() throws {
        let k = BulutOdaLink.rastgele(32)
        let dir = gecici()
        defer { try? FileManager.default.removeItem(at: dir) }
        let kutu = Kutu()
        let hub = BulutOdaHub(k: k, macName: "Test Mac", destination: { dir }, autoAccept: { false },
                              onEvent: { kutu.olay($0) }, gonder: { kutu.gonder($0) })
        var g = SahteMisafir(no: 3, k: k)
        hub.metin(#"{"t":"katildi","no":3}"#)
        hub.ikili(g.merhaba())
        try g.hostMerhaba(kutu.al()[0])
        let selam = g.json(["t": "selam", "ua": "Mozilla/5.0"])
        hub.ikili(selam)
        _ = kutu.al()
        hub.ikili(selam) // ayni sayac: olumcul
        let cid = BulutOdaHub.cid(pub: g.ozel.publicKey.x963Representation)
        #expect(kutu.tum.contains { if case .clientGone(let c) = $0 { return c == cid }; return false })
        hub.ikili(g.json(["t": "selam", "ua": "x"]))
        #expect(kutu.al().isEmpty)
        // Asiri boyutlu teklif: izin yok, yok sayilir (anahtar silindi).
        #expect(BulutOdaHub.maxDosyaBoyut == 1 << 40)
    }

    @Test func izinYuklemeIndirme() throws {
        let k = BulutOdaLink.rastgele(32)
        let dir = gecici()
        defer { try? FileManager.default.removeItem(at: dir) }
        let kutu = Kutu()
        let hub = BulutOdaHub(k: k, macName: "Test Mac", destination: { dir }, autoAccept: { false },
                              onEvent: { kutu.olay($0) }, gonder: { kutu.gonder($0) })
        var g = SahteMisafir(no: 3, k: k)
        hub.metin(#"{"t":"katildi","no":3}"#)

        // Yanlis anahtarla merhaba yok sayilir.
        var kotu = SahteMisafir(no: 4, k: Data(count: 32))
        hub.ikili(kotu.merhaba())
        #expect(kutu.al().isEmpty)
        _ = kotu

        hub.ikili(g.merhaba())
        let cevap = kutu.al()
        #expect(cevap.count == 1)
        try g.hostMerhaba(cevap[0])
        hub.ikili(g.json(["t": "selam", "ua": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Safari/604.1"]))
        let d1 = g.jsonlar(kutu.al())
        #expect(d1.first?["durum"] as? String == "bekliyor")
        #expect(d1.first?["mac"] as? String == "Test Mac")
        let cid = BulutOdaHub.cid(pub: g.ozel.publicKey.x963Representation)
        #expect(kutu.tum.contains { if case .clientNew(let c, let n, _, _) = $0 { return c == cid && n.hasPrefix("iPhone") }; return false })

        // Izin yokken teklif yok sayilir.
        hub.ikili(g.json(["t": "teklif", "aid": "a0", "dosyalar": [["ad": "x", "boyut": 1]]]))
        #expect(kutu.al().isEmpty)

        hub.allow(cid: cid, true)
        let d2 = g.jsonlar(kutu.al())
        #expect(d2.contains { $0["durum"] as? String == "izinli" })
        #expect(d2.contains { $0["t"] as? String == "gelen" })

        // Yukleme: 1.5 parca + bos dosya.
        let veri = Data((0..<(BulutOdaSabit.parca + 1000)).map { UInt8($0 & 0xFF) })
        hub.ikili(g.json(["t": "teklif", "aid": "a1", "dosyalar": [["ad": "foto.jpg", "boyut": veri.count, "degisme": 1_700_000_000],
                                                                 ["ad": "bos.txt", "boyut": 0]]]))
        #expect(kutu.tum.contains { if case .offer(let aid, _, let f, false) = $0 { return aid == "a1" && f.count == 2 }; return false })
        hub.decide(aid: "a1", accept: true)
        let y = g.jsonlar(kutu.al())
        let fidler = try #require(y.first?["fidler"] as? [Int])
        #expect(y.first?["kabul"] as? Bool == true)
        hub.ikili(g.sifrele(.parca(fid: UInt32(fidler[0]), ofset: 0, bayt: veri.prefix(BulutOdaSabit.parca))))
        hub.ikili(g.sifrele(.parca(fid: UInt32(fidler[0]), ofset: UInt64(BulutOdaSabit.parca), bayt: veri.suffix(1000))))
        hub.ikili(g.json(["t": "dosya.son", "fid": fidler[0]]))
        hub.ikili(g.json(["t": "dosya.son", "fid": fidler[1]]))
        let b = g.jsonlar(kutu.al())
        #expect(b.filter { $0["t"] as? String == "bitti" && $0["sonuc"] as? String == "tamam" }.count == 2)
        #expect(try Data(contentsOf: dir.appendingPathComponent("foto.jpg")) == veri)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("bos.txt").path))
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("foto.jpg").path)
        #expect((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 == 1_700_000_000)
        #expect(kutu.tum.contains { if case .offerDone("a1", 0) = $0 { return true }; return false })

        // Indirme: 20 MiB, pencere 16 MiB; onay gelince kalani akar.
        let kaynak = dir.appendingPathComponent("buyuk.bin")
        let boyut = 20 << 20
        let mib = Data((0..<(1 << 20)).map { UInt8(($0 / 7) & 0xFF) })
        var icerik = Data(); for i in 0..<20 { icerik.append(mib); icerik[icerik.count - 1] = UInt8(i) }
        try icerik.write(to: kaynak)
        let ids = hub.publish(cid: cid, files: [(kaynak, "buyuk.bin", "application/octet-stream", UInt64(boyut), nil)])
        #expect(g.jsonlar(kutu.al()).first?["t"] as? String == "gelen")
        hub.ikili(g.json(["t": "indir", "fid": ids[0]]))
        var alinan = Data()
        func topla(_ ds: [Data]) -> Bool {
            var son = false
            for d in ds {
                switch g.coz(d) {
                case .parca(let fid, let ofset, let bayt)?:
                    #expect(Int(fid) == ids[0]); #expect(ofset == UInt64(alinan.count)); alinan.append(bayt)
                case .json(let j)?:
                    if (try? JSONSerialization.jsonObject(with: j) as? [String: Any])?["t"] as? String == "dosya.son" { son = true }
                default: break
                }
            }
            return son
        }
        #expect(!topla(kutu.al()))
        #expect(UInt64(alinan.count) == BulutOdaSabit.pencere)
        hub.ikili(g.json(["t": "tamam", "fid": ids[0], "ofset": 8 << 20]))
        #expect(topla(kutu.al()))
        #expect(alinan == (try Data(contentsOf: kaynak)))
        hub.ikili(g.json(["t": "tamam", "fid": ids[0], "ofset": boyut]))
        #expect(kutu.tum.contains { if case .sendDone(let c, let f) = $0 { return c == cid && f == ids[0] }; return false })

        // Ayrilma: istemci gider, sure baslar.
        #expect(hub.expiresAt == .distantFuture)
        hub.metin(#"{"t":"ayrildi","no":3}"#)
        #expect(kutu.tum.contains { if case .clientGone(let c) = $0 { return c == cid }; return false })
        #expect(hub.expiresAt < .distantFuture)
    }

    @Test func kopmadaYarimYuklemeSilinir() throws {
        let k = BulutOdaLink.rastgele(32)
        let dir = gecici()
        defer { try? FileManager.default.removeItem(at: dir) }
        let kutu = Kutu()
        let hub = BulutOdaHub(k: k, macName: "M", destination: { dir }, autoAccept: { true },
                              onEvent: { kutu.olay($0) }, gonder: { kutu.gonder($0) })
        var g = SahteMisafir(no: 1, k: k)
        hub.ikili(g.merhaba())
        try g.hostMerhaba(kutu.al()[0])
        hub.ikili(g.json(["t": "selam", "ua": "x"]))
        let cid = BulutOdaHub.cid(pub: g.ozel.publicKey.x963Representation)
        hub.allow(cid: cid, true)
        _ = kutu.al()
        hub.ikili(g.json(["t": "teklif", "aid": "b1", "dosyalar": [["ad": "a.bin", "boyut": 10]]]))
        let fid = try #require(g.jsonlar(kutu.al()).first?["fidler"] as? [Int]).first!
        hub.ikili(g.sifrele(.parca(fid: UInt32(fid), ofset: 0, bayt: Data([1, 2, 3]))))
        hub.koptu()
        #expect(kutu.tum.contains { if case .aborted("b1", _) = $0 { return true }; return false })
        let kalan = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(kalan.isEmpty)
    }
}
