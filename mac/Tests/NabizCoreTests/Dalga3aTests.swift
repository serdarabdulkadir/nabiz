import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// Kamera, tarama, kumanda (docs/protokol.md bolum 22).

private func vectors(file: String = #filePath) throws -> [String: Any] {
    var url = URL(fileURLWithPath: file)
    for _ in 0..<4 { url.deleteLastPathComponent() }
    let d = try Data(contentsOf: url.appendingPathComponent("docs/fixtures/vectors.json"))
    return try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
}

private func unhex(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

private func kb(_ k: SymmetricKey) -> Data { k.withUnsafeBytes { Data($0) } }

private func roundTrip(_ json: String) throws -> (PeerMessage, Bool) {
    let data = Data(json.utf8)
    let env = try PeerCodec.decode(data)
    let again = try PeerCodec.encode(env)
    let a = try JSONSerialization.jsonObject(with: data) as! NSObject
    let b = try JSONSerialization.jsonObject(with: again) as! NSObject
    return (env.message, a == b)
}

@Test func kameraMesajlari() throws {
    var (m, same) = try roundTrip(#"{"t":"kamera.ac","lens":"arka","boy":1080,"fps":60}"#)
    #expect(m == .kameraAc(KameraAc(lens: .arka, boy: 1080, fps: 60)) && same)
    (m, same) = try roundTrip(#"{"t":"kamera.durum","acik":false,"hata":"mesgul"}"#)
    #expect(m == .kameraDurum(KameraDurum(acik: false, hata: .mesgul)) && same)
    (m, same) = try roundTrip(#"{"t":"kamera.ayar","odak":{"x":0.5,"y":0.25},"fener":false}"#)
    #expect(m == .kameraAyar(KameraAyar(fener: false, odak: KameraOdak(x: 0.5, y: 0.25))) && same)
    (m, same) = try roundTrip(#"{"t":"kamera.foto","istekId":"abc"}"#)
    #expect(m == .kameraFoto(istekId: "abc") && same)
    (m, same) = try roundTrip(#"{"t":"kamera.kapat"}"#); #expect(m == .kameraKapat && same)
    (m, same) = try roundTrip(#"{"t":"tara.iste"}"#); #expect(m == .taraIste && same)
    // Bilinmeyen hata kodu olumcul degil.
    let env = try PeerCodec.decode(Data(#"{"t":"kamera.durum","acik":false,"hata":"yeni_kod"}"#.utf8))
    #expect(env.message == .kameraDurum(KameraDurum(acik: false, hata: .desteklenmiyor)))
    #expect(KameraAc(lens: .on, boy: 1080, fps: 60).uzakSinirli() == KameraAc(lens: .on, boy: 720, fps: 30))
}

@Test func kumandaMesajlari() throws {
    var (m, same) = try roundTrip(#"{"t":"kumanda.fare","dx":1.5,"dy":-2}"#)
    #expect(m == .kumandaFare(dx: 1.5, dy: -2) && same)
    (m, same) = try roundTrip(#"{"t":"kumanda.tik","tus":"sag","cift":true}"#)
    #expect(m == .kumandaTik(KumandaTik(tus: .sag, cift: true)) && same)
    (m, same) = try roundTrip(#"{"t":"kumanda.kaydir","dx":0,"dy":12}"#)
    #expect(m == .kumandaKaydir(dx: 0, dy: 12) && same)
    (m, same) = try roundTrip(#"{"t":"kumanda.klavye","tus":"enter","ek":["cmd"]}"#)
    #expect(m == .kumandaKlavye(KumandaKlavye(tus: "enter", ek: ["cmd"])) && same)
    (m, same) = try roundTrip(#"{"t":"kumanda.durum","izin":true}"#)
    #expect(m == .kumandaDurum(izin: true) && same)
}

@Test func kameraAnahtarVektoru() throws {
    let v = try #require(try vectors()["kamera"] as? [String: Any])
    let ikm = unhex(try #require((try vectors()["aktar"] as? [String: Any])?["ikm"] as? String))
    let oturum = try #require(v["oturum"] as? String)
    #expect(KameraCrypto.salt(oturum: oturum) == unhex(try #require(v["salt"] as? String)))
    let k = try KameraCrypto.deriveKeys(sessionKeyMaterial: ikm, oturum: oturum)
    #expect(kb(k.telToMac) == unhex(try #require(v["telToMac"] as? String)))
    #expect(kb(k.macToTel) == unhex(try #require(v["macToTel"] as? String)))
    #expect(throws: PeerCryptoError.self) { try KameraCrypto.deriveKeys(sessionKeyMaterial: Data(count: 32), oturum: oturum) }

    // Cerceve vektoru.
    let au = unhex(try #require(v["au"] as? String))
    let pts = UInt64(try #require(v["pts_us"] as? Int))
    let plain = try KameraFraming.encodeVideo(ptsUs: pts, anahtarKare: true, au: au)
    #expect(plain == unhex(try #require(v["plaintext"] as? String)))
    #expect(try KameraFraming.decode(plain) == .video(ptsUs: pts, anahtarKare: true, au: au))

    // Telefon muhurler, Mac acar; tekrar reddedilir.
    var tel = KameraCipher(role: .telefon, keys: k)
    var mac = KameraCipher(role: .mac, keys: k)
    let p = try tel.seal(plain)
    let acik = try mac.open(p)
    #expect(acik == plain)
    var tekrarRed = false
    do { _ = try mac.open(p) } catch { tekrarRed = true }
    #expect(tekrarRed)
    let geri = try mac.seal(KameraFraming.encodeControl(Data("{}".utf8)))
    let geriAcik = try tel.open(geri)
    #expect(try KameraFraming.decode(geriAcik) == .kontrol(Data("{}".utf8)))
}

@Test func kameraCerceveHatalari() throws {
    #expect(throws: KameraFrameError.bos) { try KameraFraming.decode(Data()) }
    #expect(throws: KameraFrameError.kisaVideo) { try KameraFraming.decode(Data([3, 0, 0])) }
    #expect(throws: KameraFrameError.bilinmeyenTur(2)) { try KameraFraming.decode(Data([2, 0])) }
    #expect(throws: KameraFrameError.cokBuyuk(KameraFraming.maxAU + 1)) {
        try KameraFraming.encodeVideo(ptsUs: 0, anahtarKare: false, au: Data(count: KameraFraming.maxAU + 1))
    }
    let f = try KameraFraming.encodeVideo(ptsUs: 1, anahtarKare: false, au: Data([9]))
    #expect(try KameraFraming.decode(f) == .video(ptsUs: 1, anahtarKare: false, au: Data([9])))
    #expect(KameraFraming.baglanOturum(KameraFraming.baglanJSON(oturum: "u-1")) == "u-1")
    #expect(KameraFraming.baglanOturum(Data(#"{"t":"aktar.baglan","aid":"x"}"#.utf8)) == nil)
    #expect(UzakOdaHub.ilkMesajTuru(Data(#"{"t":"kamera.baglan","oturum":"x"}"#.utf8)) == .aktar)
}

@Test func annexBAyirma() {
    let au = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5, 6])
    let n = H264AnnexB.nalBirimleri(au)
    #expect(n == [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 4, 5, 6])])
    #expect(n.map(H264AnnexB.tur) == [7, 8, 5])
    #expect(H264AnnexB.avcc(n) == Data([0, 0, 0, 4, 0x65, 4, 5, 6]))
}

@Test func kumandaTusEslemesi() {
    #expect(KumandaEslem.tusKodu("enter") == 36 && KumandaEslem.tusKodu("esc") == 53 && KumandaEslem.tusKodu("sil") == 51)
    #expect(KumandaEslem.tusKodu("tab") == 48 && KumandaEslem.tusKodu("bosluk") == 49)
    #expect(KumandaEslem.tusKodu("sol") == 123 && KumandaEslem.tusKodu("sag") == 124)
    #expect(KumandaEslem.tusKodu("asagi") == 125 && KumandaEslem.tusKodu("yukari") == 126)
    #expect(KumandaEslem.tusKodu("bilinmeyen") == nil)
    #expect(KumandaEslem.bayraklar(["cmd", "shift"]) == 0x0012_0000)
    #expect(KumandaEslem.bayraklar(["opt", "ctrl", "yok"]) == 0x000C_0000)
    #expect(KumandaEslem.bayraklar(nil) == 0)
    // Metin parcalama: vekil cifti bolunmez.
    let p = KumandaEslem.metinParcalari(String(repeating: "a", count: 19) + "😀b", parca: 20)
    #expect(p.count == 2 && p[0].count == 19 && p[1].count == 3)
    #expect(KumandaEslem.metinParcalari("").isEmpty)
}

@Test func hizSinirlayici() {
    var h = HizSinirlayici(limit: 3)
    let sonuc = [0, 0.1, 0.2, 0.5, 1.05, 1.06].map { h.izinVer(simdi: $0) }
    #expect(sonuc == [true, true, true, false, true, false])   // 1.05'te 0 pencereden dustu
    #expect(KumandaPolitika.sinirlanir(.kumandaFare(dx: 1, dy: 1)))
    #expect(!KumandaPolitika.sinirlanir(.kumandaTik(KumandaTik(tus: .sol))))
}
