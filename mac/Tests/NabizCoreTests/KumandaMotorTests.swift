import Testing
import Foundation
@testable import NabizCore

// Kumanda uctan uca: telefonun yolladigi ham JSON -> sifreli oturum -> Mac oturumu `.mesaj` -> yonlendirme
// (KumandaPolitika.kumandaMesaji, PhoneModel ayni kurali kullanir) -> KumandaMotor -> sahte CGEvent ortami.

@MainActor
private final class SahteOrtam: KumandaOrtam {
    var ayarAcik = true
    var izin = true
    var konum = CGPoint(x: 100, y: 100)
    var ekranlar = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var ana = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var dogal = true
    var saat: TimeInterval = 1000
    var olaylar: [KumandaOlay] = []
    var izinIstendi = 0

    func izinVar() -> Bool { izin }
    func imlec() -> CGPoint { konum }
    func tumEkranlar() -> CGRect { ekranlar }
    func anaEkran() -> CGRect { ana }
    func dogalKaydirma() -> Bool { dogal }
    func simdi() -> TimeInterval { saat }
    func gonder(_ olay: KumandaOlay) {
        olaylar.append(olay)
        if case .fare(_, _, let p, _, _, _) = olay { konum = p }
    }
    func izinGerekli() { izinIstendi += 1 }
}

private func hello(_ n: String, _ p: String) -> PeerHello { PeerHello(ad: n, surum: "1", cihazId: n, platform: p) }

/// Sabitlenmis anahtarlarla kurulu oturum cifti (SAS'siz).
private func kuruluCift() -> (mac: PeerSession, tel: PeerSession) {
    let mi = PeerIdentity(), pi = PeerIdentity()
    var mac = PeerSession(role: .mac, identity: mi, hello: hello("Mac", "mac"), pinnedPeerKey: pi.publicKey)
    var tel = PeerSession(role: .telefon, identity: pi, hello: hello("Pixel", "android"), pinnedPeerKey: mi.publicKey)
    var m = mac.start(), t = tel.start()
    while !m.frames.isEmpty || !t.frames.isEmpty {
        let telA = m.frames, macA = t.frames
        m = .init(); t = .init()
        for f in telA { t.frames += tel.receive(f).frames }
        for f in macA { m.frames += mac.receive(f).frames }
    }
    return (mac, tel)
}

/// Telefon tarafi ham JSON'u (Android Dalga3Codec bicimi) sifreler; Mac oturumu cozer, gelen mesajlar doner.
private func telefondanGonder(_ json: String, _ cift: inout (mac: PeerSession, tel: PeerSession)) throws -> [PeerEnvelope] {
    let env = try PeerCodec.decode(Data(json.utf8))
    let paket = try cift.tel.send(env)
    var out: [PeerEnvelope] = []
    for e in cift.mac.receive(paket).events {
        switch e {
        case .mesaj(let m): out.append(m)
        case .bilinmeyenTip(let t): Issue.record("bilinmeyen_tip: \(t)")
        default: break
        }
    }
    return out
}

@MainActor @Test func kumandaFareUctanUcaIsleyiciyeUlasir() throws {
    var cift = kuruluCift()
    #expect(cift.mac.state == .kurulu && cift.tel.state == .kurulu)
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    let gelen = try telefondanGonder(#"{"t":"kumanda.fare","dx":12.5,"dy":-3.25}"#, &cift)
    #expect(gelen.count == 1)
    for env in gelen {
        #expect(KumandaPolitika.kumandaMesaji(env.message))
        #expect(motor.isle(env.message, ortam: ortam) == .islendi)
    }
    // Mevcut konum + delta, sol ust koken.
    #expect(ortam.olaylar == [.fare(.tasi, tus: .sol, nokta: CGPoint(x: 112.5, y: 96.75), dx: 12.5, dy: -3.25)])
}

@MainActor @Test func kumandaTumTiplerOturumdanGecer() throws {
    var cift = kuruluCift()
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    let jsonlar = [
        #"{"t":"kumanda.tik","tus":"sol"}"#,
        #"{"t":"kumanda.kaydir","dx":0,"dy":-40}"#,
        #"{"t":"kumanda.klavye","tus":"enter","ek":["cmd"]}"#,
        #"{"t":"kumanda.mutlak","x":0.5,"y":0.5,"tik":"sag"}"#,
    ]
    for j in jsonlar {
        for env in try telefondanGonder(j, &cift) { #expect(motor.isle(env.message, ortam: ortam) == .islendi, "\(j)") }
    }
    #expect(ortam.olaylar.contains(.kaydir(dx: 0, dy: -40)))
    #expect(ortam.olaylar.contains(.tus(kod: 36, bayrak: 0x0010_0000)))
    #expect(ortam.olaylar.suffix(2) == [.fare(.asagi, tus: .sag, nokta: CGPoint(x: 720, y: 450)),
                                        .fare(.yukari, tus: .sag, nokta: CGPoint(x: 720, y: 450))])
}

@MainActor @Test func izinYokVeAyarKapali() {
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    ortam.izin = false
    #expect(motor.isle(.kumandaFare(dx: 1, dy: 1), ortam: ortam) == .izinYok)
    #expect(ortam.izinIstendi == 1 && ortam.olaylar.isEmpty)
    ortam.izin = true; ortam.ayarAcik = false
    #expect(motor.isle(.kumandaFare(dx: 1, dy: 1), ortam: ortam) == .ayarKapali)
    #expect(motor.isle(.ping, ortam: ortam) == .yokSayildi)
    #expect(ortam.olaylar.isEmpty)
}

@MainActor @Test func fareEkranSinirinaKirpilirVeSuruklemeOlur() {
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    motor.isle(.kumandaFare(dx: 5000, dy: -5000), ortam: ortam)
    #expect(ortam.konum == CGPoint(x: 1439, y: 0))
    motor.isle(.kumandaTik(KumandaTik(tus: .sol, basili: true)), ortam: ortam)
    motor.isle(.kumandaFare(dx: -10, dy: 10), ortam: ortam)
    #expect(ortam.olaylar.last == .fare(.surukle, tus: .sol, nokta: CGPoint(x: 1429, y: 10), dx: -10, dy: 10))
    motor.birak(ortam: ortam)
    #expect(ortam.olaylar.last == .fare(.yukari, tus: .sol, nokta: CGPoint(x: 1429, y: 10)))
    #expect(motor.suruklenen == nil)
}

@MainActor @Test func hizSiniriTikVeBasmaBirakmayiYutmaz() {
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    var islenen = 0
    for _ in 0..<200 where motor.isle(.kumandaFare(dx: 1, dy: 0), ortam: ortam) == .islendi { islenen += 1 }
    #expect(islenen == KumandaPolitika.macLimit)
    #expect(motor.isle(.kumandaTik(KumandaTik(tus: .sol)), ortam: ortam) == .islendi)
    #expect(motor.isle(.kumandaKlavye(KumandaKlavye(metin: "a")), ortam: ortam) == .islendi)
    #expect(motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.1, y: 0.1)), ortam: ortam) == .sinirlandi)
    #expect(motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.1, y: 0.1, basili: true)), ortam: ortam) == .islendi)   // basma
    #expect(motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.2, y: 0.2, basili: true)), ortam: ortam) == .sinirlandi) // surukleme hareketi
    #expect(motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.2, y: 0.2, basili: false)), ortam: ortam) == .islendi)  // birakma
    #expect(motor.suruklenen == nil)
    ortam.saat += 1.1
    #expect(motor.isle(.kumandaFare(dx: 1, dy: 0), ortam: ortam) == .islendi)
}

@MainActor @Test func mutlakNoktaVeTikler() {
    let ortam = SahteOrtam()
    ortam.ana = CGRect(x: 0, y: 0, width: 2000, height: 1000)
    var motor = KumandaMotor()
    motor.isle(.kumandaMutlak(KumandaMutlak(x: 1.5, y: -1)), ortam: ortam)
    #expect(ortam.olaylar.last == .fare(.tasi, tus: .sol, nokta: CGPoint(x: 1999, y: 0)))
    ortam.olaylar = []
    motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.25, y: 0.5, tik: .cift)), ortam: ortam)
    let p = CGPoint(x: 500, y: 500)
    #expect(ortam.olaylar == [.fare(.tasi, tus: .sol, nokta: p),
                              .fare(.asagi, tus: .sol, nokta: p), .fare(.yukari, tus: .sol, nokta: p),
                              .fare(.asagi, tus: .sol, nokta: p, sayi: 2), .fare(.yukari, tus: .sol, nokta: p, sayi: 2)])
    ortam.olaylar = []
    motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.1, y: 0.1, basili: true)), ortam: ortam)
    motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.2, y: 0.1, basili: true)), ortam: ortam)
    motor.isle(.kumandaMutlak(KumandaMutlak(x: 0.3, y: 0.1, basili: false)), ortam: ortam)
    #expect(ortam.olaylar == [.fare(.tasi, tus: .sol, nokta: CGPoint(x: 200, y: 100)),
                              .fare(.asagi, tus: .sol, nokta: CGPoint(x: 200, y: 100)),
                              .fare(.surukle, tus: .sol, nokta: CGPoint(x: 400, y: 100)),
                              .fare(.surukle, tus: .sol, nokta: CGPoint(x: 600, y: 100)),
                              .fare(.yukari, tus: .sol, nokta: CGPoint(x: 600, y: 100))])
}

@MainActor @Test func kaydirmaDogalAyaraGoreVeMetinParcalanir() {
    let ortam = SahteOrtam()
    var motor = KumandaMotor()
    ortam.dogal = false
    motor.isle(.kumandaKaydir(dx: 3, dy: 9999), ortam: ortam)
    #expect(ortam.olaylar == [.kaydir(dx: -3, dy: -2000)])
    ortam.olaylar = []
    motor.isle(.kumandaKlavye(KumandaKlavye(metin: String(repeating: "x", count: 45))), ortam: ortam)
    #expect(ortam.olaylar.count == 3)
}

@Test func mutlakVeOnizlemeMesajlari() throws {
    func tur(_ j: String) throws -> PeerMessage {
        let env = try PeerCodec.decode(Data(j.utf8))
        let again = try PeerCodec.encode(env)
        let a = try JSONSerialization.jsonObject(with: Data(j.utf8)) as! NSObject
        let b = try JSONSerialization.jsonObject(with: again) as! NSObject
        #expect(a == b, "\(j)")
        return env.message
    }
    #expect(try tur(#"{"t":"kumanda.mutlak","x":0.5,"y":0.25,"tik":"sol"}"#) == .kumandaMutlak(KumandaMutlak(x: 0.5, y: 0.25, tik: .sol)))
    #expect(try tur(#"{"t":"kumanda.mutlak","x":0,"y":1,"basili":true}"#) == .kumandaMutlak(KumandaMutlak(x: 0, y: 1, basili: true)))
    #expect(try tur(#"{"t":"macdosya.onizle","id":70,"yol":"Resimler/a.jpg","en":1024}"#) == .macdosyaOnizle(MacDosyaOnizle(yol: "Resimler/a.jpg", en: 1024)))
    #expect(try tur(#"{"t":"macdosya.onizleme","id":70,"yol":"b.pdf","jpeg":"AA==","w":10,"h":20,"tur":"application/pdf","sayfa":3}"#)
        == .macdosyaOnizleme(MacDosyaOnizleme(yol: "b.pdf", jpeg: "AA==", w: 10, h: 20, tur: "application/pdf", sayfa: 3)))
    // Bilinmeyen tik olumcul degil: yalniz tasi.
    let env = try PeerCodec.decode(Data(#"{"t":"kumanda.mutlak","x":0.1,"y":0.1,"tik":"yeni"}"#.utf8))
    #expect(env.message == .kumandaMutlak(KumandaMutlak(x: 0.1, y: 0.1)))
    #expect(MacDosyaOnizle(yol: "a").etkinEn == 2048)
    #expect(MacDosyaOnizle(yol: "a", en: 10).etkinEn == JpegSigdirma.enKucukEn)
    #expect(MacDosyaOnizle(yol: "a", en: 99_999).etkinEn == MacDosyaOnizle.enFazlaEn)
}

@Test func izinPolitikasiYalnizBirKez() {
    #expect(IzinPolitikasi.kendiligindenIstem(verildi: false, ozellikAcik: true, dahaOnceSoruldu: false))
    #expect(!IzinPolitikasi.kendiligindenIstem(verildi: true, ozellikAcik: true, dahaOnceSoruldu: false))
    #expect(!IzinPolitikasi.kendiligindenIstem(verildi: false, ozellikAcik: false, dahaOnceSoruldu: false))
    #expect(!IzinPolitikasi.kendiligindenIstem(verildi: false, ozellikAcik: true, dahaOnceSoruldu: true))
}
