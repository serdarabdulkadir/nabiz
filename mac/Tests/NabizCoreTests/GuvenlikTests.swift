import Testing
import Foundation
@testable import NabizCore

// Guvenlik denetimi duzeltmeleri: bekleyen mesaj tavani, adres geri cevirme, aday onceligi, kumanda karari,
// gosterge, LocalSend hiz siniri, gizli dosya izinleri.

private func merhaba(_ n: String, _ p: String) -> PeerHello { PeerHello(ad: n, surum: "1", cihazId: n, platform: p) }

/// Ilk eslesme: iki uc SAS bekler; telefon onaylar (kurulu), Mac henuz onaylamaz (gelenler bekletilir).
private func sasBekleyenMac() -> (mac: PeerSession, tel: PeerSession) {
    var mac = PeerSession(role: .mac, identity: PeerIdentity(), hello: merhaba("Mac", "mac"), pinnedPeerKey: nil)
    var tel = PeerSession(role: .telefon, identity: PeerIdentity(), hello: merhaba("Pixel", "android"), pinnedPeerKey: nil)
    var m = mac.start().frames, t = tel.start().frames
    while !m.isEmpty || !t.isEmpty {
        let telA = m, macA = t
        m = []; t = []
        for f in telA { t += tel.receive(f).frames }
        for f in macA { m += mac.receive(f).frames }
    }
    for f in tel.confirmSAS(accepted: true).frames { _ = mac.receive(f) }   // telefonun hello'su bekletilir
    return (mac, tel)
}

@Test func bekleyenMesajAdetTavaniOturumuKapatir() throws {
    var (mac, tel) = sasBekleyenMac()
    #expect(mac.state == .sasBekliyor && tel.state == .kurulu)
    var kapanis: [PeerSessionEvent] = []
    for i in 0..<(PeerSession.heldMaxCount + 2) {
        let f = try tel.send(PeerEnvelope(.ping, id: i))
        kapanis += mac.receive(f).events
        if mac.state == .kapali { break }
    }
    #expect(mac.state == .kapali)
    #expect(kapanis.contains(.kapandi(.bekleyenTasti)))
}

@Test func bekleyenMesajTavanAltindaOnaydaTeslimEdilir() throws {
    var (mac, tel) = sasBekleyenMac()
    for i in 0..<4 { _ = mac.receive(try tel.send(PeerEnvelope(.ping, id: i))) }
    let out = mac.confirmSAS(accepted: true)
    #expect(mac.state == .kurulu)
    #expect(out.events.filter { if case .mesaj = $0 { true } else { false } }.count == 5)   // hello + 4 ping
}

@Test func basarisizElSikismaAdresiGeriCevirir() {
    var s = ElSikismaSiniri()
    let ip = "192.168.1.9"
    for i in 0..<5 { s.basarisiz(ip, simdi: 100 + Double(i)) }
    #expect(!s.engelli(ip, simdi: 105))             // 5 basarisiz: henuz degil
    s.basarisiz(ip, simdi: 106)                      // 10 sn icinde 6.
    #expect(s.engelli(ip, simdi: 107))
    #expect(!s.engelli("192.168.1.10", simdi: 107))  // baska adres etkilenmez
    #expect(s.engelli(ip, simdi: 135.9))
    #expect(!s.engelli(ip, simdi: 136.1))           // 30 sn sonra kalkar
}

@Test func yavasBasarisizliklarEngellemez() {
    var s = ElSikismaSiniri()
    for i in 0..<20 { s.basarisiz("10.0.0.1", simdi: Double(i) * 3) }   // pencerede en cok 4
    #expect(!s.engelli("10.0.0.1", simdi: 61))
}

@Test func pinliAdayKorunurPinsizDevredilir() {
    var s = ConnectionSlots()
    #expect(s.opened(1) == .aday)
    #expect(s.opened(2, candidatePinned: true) == .reddet)
    #expect(s.opened(3, candidatePinned: false) == .devral(1))
    #expect(s.candidate == 3)
    #expect(ConnectionSlots.candidateTimeout == 3)
}

@Test func kumandaKarariVarsayilanKapali() {
    #expect(KumandaKarar.karar(ayar: nil, uzakAyar: nil, uzak: false, kesildi: false, kilitli: false) == .kapali)
    #expect(KumandaKarar.karar(ayar: false, uzakAyar: true, uzak: false, kesildi: false, kilitli: false) == .kapali)
    #expect(KumandaKarar.karar(ayar: true, uzakAyar: nil, uzak: false, kesildi: false, kilitli: false) == .izinli)
}

@Test func kumandaKarariUzakAyriAyarIster() {
    #expect(KumandaKarar.karar(ayar: true, uzakAyar: nil, uzak: true, kesildi: false, kilitli: false) == .uzakKapali)
    #expect(KumandaKarar.karar(ayar: true, uzakAyar: false, uzak: true, kesildi: false, kilitli: false) == .uzakKapali)
    #expect(KumandaKarar.karar(ayar: true, uzakAyar: true, uzak: true, kesildi: false, kilitli: false) == .izinli)
    #expect(!KumandaKarar.uzakKapali.bildirilir)
}

@Test func kumandaKarariKilitVeKes() {
    let kilit = KumandaKarar.karar(ayar: true, uzakAyar: nil, uzak: false, kesildi: false, kilitli: true)
    #expect(kilit == .kilitli)
    #expect(kilit.bildirilir)   // olaylar yok sayilir ama izin dalgalanmaz
    let kes = KumandaKarar.karar(ayar: true, uzakAyar: nil, uzak: false, kesildi: true, kilitli: false)
    #expect(kes == .kesildi && !kes.bildirilir)
}

@Test func gostergeIkiDakikadaKalkar() {
    let son: [UzakErisimTuru: TimeInterval] = [.kumanda: 100, .ekran: 150]
    #expect(UzakGostergePolitika.gorunur(son, simdi: 160) == [.ekran, .kumanda])
    #expect(UzakGostergePolitika.gorunur(son, simdi: 221) == [.ekran])
    #expect(UzakGostergePolitika.gorunur(son, simdi: 271).isEmpty)
}

@Test func localSendHizSiniriDakikadaAlti() {
    var s = LsHizSiniri()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func dene(_ ip: String, _ sn: Double) -> Bool { s.izinVer(ip, simdi: t0.addingTimeInterval(sn)) }
    var ilk: [Bool] = []
    for i in 0..<6 { ilk.append(dene("10.0.0.2", Double(i))) }
    #expect(ilk.allSatisfy { $0 })
    let yedinci = dene("10.0.0.2", 10), baska = dene("10.0.0.3", 10), sonra = dene("10.0.0.2", 61)
    #expect(!yedinci)
    #expect(baska)    // IP basina
    #expect(sonra)    // pencere kaydi
}

private final class SessizOlaylar: LsReceiveEvents, @unchecked Sendable {
    func ask(sessionId: String, sender: LsInfo, ip: String, files: [AktarDosya]) {}
    func progress(sessionId: String, bytes: Int64) {}
    func fileDone(sessionId: String, fid: Int, url: URL) {}
    func finished(sessionId: String, end: LsEnd, detail: String?) {}
}

@Test func localSendPrepareUploadYedincide429() {
    let olaylar = SessizOlaylar()
    let core = LsReceiverCore(selfInfo: { LsInfo(alias: "Ben", fingerprint: "fp") },
                              destination: { FileManager.default.temporaryDirectory }, events: olaylar)
    let govde = Data("{}".utf8)   // gecersiz istek: 400, ama sinir once sayilir
    var kodlar: [Int] = []
    for _ in 0..<7 {
        core.handle(method: "POST", path: LsConst.api + "/prepare-upload", query: [:], body: govde, ip: "10.0.0.7") { kodlar.append($0.status) }
    }
    #expect(kodlar.prefix(6).allSatisfy { $0 != 429 })
    #expect(kodlar.last == 429)
}

@Test func gizliDosyaIzinleri() throws {
    let kok = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-gizli-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: kok) }
    let dizin = kok.appendingPathComponent("Nabiz")
    let url = dizin.appendingPathComponent("identity.key")
    try GizliDosya.yaz(Data("bir".utf8), to: url)
    try GizliDosya.yaz(Data("iki".utf8), to: url)   // uzerine yazim
    #expect(try Data(contentsOf: url) == Data("iki".utf8))
    let fa = try FileManager.default.attributesOfItem(atPath: url.path)
    #expect((fa[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    // Dizin genis izne cekilse de bir sonraki yazim 0700'e zorlar.
    chmod(dizin.path, 0o755)
    try GizliDosya.yaz(Data("uc".utf8), to: url)
    let da = try FileManager.default.attributesOfItem(atPath: dizin.path)
    #expect((da[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    // Gecici dosya kalmaz.
    #expect(try FileManager.default.contentsOfDirectory(atPath: dizin.path) == ["identity.key"])
}

@Test func yedektenDislaVeIzinDuzeltme() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("gd-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("identity.key")
    try GizliDosya.yaz(Data([1, 2, 3]), to: f)
    chmod(f.path, 0o644); chmod(d.path, 0o755)
    GizliDosya.izinleriDuzelt(dosya: f)
    var a = stat(); stat(f.path, &a)
    var b = stat(); stat(d.path, &b)
    #expect(a.st_mode & 0o777 == 0o600 && b.st_mode & 0o777 == 0o700)
    #expect(try f.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    #expect(try d.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@Test func bildirimKopyaDizini0700veKalintiTemizlenir() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("bk-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: d) }
    let kaynak = d.appendingPathComponent("kaynak"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try Data([1]).write(to: kaynak)
    let hedef = d.appendingPathComponent("kopya")
    _ = try BildirimDB.kopyala(kaynak, hedef: hedef)
    var s = stat(); stat(hedef.path, &s)
    #expect(s.st_mode & 0o777 == 0o700)
    BildirimDB.kalintiTemizle(hedef: hedef)
    #expect(!FileManager.default.fileExists(atPath: hedef.path))
}

@Test func aiIzniVarsayilanKapaliVeKayitliAyarSurer() {
    let ad = "nabiz-test-\(UUID().uuidString)"
    let u = UserDefaults(suiteName: ad)!
    defer { u.removePersistentDomain(forName: ad) }
    #expect(!AIConsent.granted(.claude, defaults: u))
    AIConsent.migrate(savedEnabled: ["codex"], defaults: u)
    #expect(AIConsent.granted(.codex, defaults: u) && !AIConsent.granted(.claude, defaults: u))
    AIConsent.migrate(savedEnabled: ["claude"], defaults: u)   // ikinci cagri etkisiz
    #expect(!AIConsent.granted(.claude, defaults: u))
    AIConsent.grant(.cursor, defaults: u)
    #expect(AIConsent.granted(.cursor, defaults: u))
    let i = AIIssue.from(.needsConsent, provider: .cursor)
    #expect(i.action == .consent && i.actionTitle != nil && i.text == AIConsent.explanation(.cursor))
}
