import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// Acil uzak masaustu (acil-uzak/main.go + izle.html). Vektor Go `cipher.NewGCM` ile uretildi:
// anahtar 00..1f, nonce a0..ab; duz yukler asagida.

private func unhex(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

private let vektorKod = "MDEyMzQ1Njc4OWFiY2RlZg.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
private let goKare = "a0a1a2a3a4a5a6a7a8a9aaabe71d7c2f958152fa2587e937a33a2ab46a1286d647433a5757"
private let goBilgi = "a0a1a2a3a4a5a6a7a8a9aaabe54d064c2eeb60d60e02eea06603a1ac50c73860f3d926a82d3406d5bc170764f2122893cb577d26f17a34ea6c24e87387740d328e9582"
private let goGirdi = "a0a1a2a3a4a5a6a7a8a9aaabe4635e5967f120de40185d0911dd0a42e6443b15a488ab1e4493"

@Test func acilUzakKodAyristirir() throws {
    let k = try AcilUzakKod("  \(vektorKod)\n")
    #expect(k.oda == "MDEyMzQ1Njc4OWFiY2RlZg")
    #expect(k.anahtar.withUnsafeBytes { Data($0) } == Data(0..<32))
    #expect(k.url.absoluteString == "wss://nabiz.nabiz-bulut-oda.workers.dev/ws/MDEyMzQ1Njc4OWFiY2RlZg?r=g")
    #expect(throws: AcilUzakKodHata.bicim) { try AcilUzakKod("kisa.AAEC") }
    #expect(throws: AcilUzakKodHata.bicim) { try AcilUzakKod("MDEyMzQ1Njc4OWFiY2RlZg") }
    #expect(throws: AcilUzakKodHata.bicim) { try AcilUzakKod("MDEyMzQ1Njc4OWF!Y2RlZg.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8") }
    #expect(throws: AcilUzakKodHata.anahtar) { try AcilUzakKod("MDEyMzQ1Njc4OWFiY2RlZg.AAECAwQF") }
}

@Test func acilUzakGoVektoruCozulur() throws {
    let k = try AcilUzakKod(vektorKod)
    let kare = try #require(AcilUzakKripto.coz(unhex(goKare), anahtar: k.anahtar))
    #expect(AcilUzakGelen(duz: kare) == .kare(genislik: 1280, yukseklik: 720, jpeg: Data("JPEG".utf8)))
    let bilgi = try #require(AcilUzakKripto.coz(unhex(goBilgi), anahtar: k.anahtar))
    #expect(AcilUzakGelen(duz: bilgi) == .bilgi("Uzak bilgisayar kapandı: Süre doldu."))
    // Bozuk etiket / kisa / yanlis anahtar: nil.
    var bozuk = unhex(goKare); bozuk[bozuk.count - 1] ^= 1
    #expect(AcilUzakKripto.coz(bozuk, anahtar: k.anahtar) == nil)
    #expect(AcilUzakKripto.coz(Data(count: 20), anahtar: k.anahtar) == nil)
    #expect(AcilUzakKripto.coz(unhex(goKare), anahtar: SymmetricKey(size: .bits256)) == nil)
}

@Test func acilUzakSifrelemeGoIleAyni() throws {
    let k = try AcilUzakKod(vektorKod)
    let nonce = try AES.GCM.Nonce(data: Data((0..<12).map { UInt8(0xA0 + $0) }))
    #expect(AcilUzakGirdi.onay.yuk() == Data([2]) + Data(#"{"t":"a"}"#.utf8))
    #expect(try AcilUzakKripto.sifrele(AcilUzakGirdi.onay.yuk(), anahtar: k.anahtar, nonce: nonce) == unhex(goGirdi))
    // Rastgele nonce ile gidis-donus.
    let c = try AcilUzakKripto.sifrele(Data([2, 1, 2, 3]), anahtar: k.anahtar)
    #expect(c.count == 12 + 4 + 16)
    #expect(AcilUzakKripto.coz(c, anahtar: k.anahtar) == Data([2, 1, 2, 3]))
}

@Test func acilUzakGirdiJSON() throws {
    func json(_ g: AcilUzakGirdi) throws -> [String: Any] {
        let y = g.yuk()
        #expect(y.first == 2)
        return try #require(try JSONSerialization.jsonObject(with: y.dropFirst()) as? [String: Any])
    }
    let m = try json(.hareket(x: 1.5, y: 0.25))
    #expect(m["t"] as? String == "m" && m["x"] as? Double == 1 && m["y"] as? Double == 0.25 && m.count == 3)
    let d = try json(.dugme(basili: true, dugme: 2, x: 0.5, y: 0.5))
    #expect(d["t"] as? String == "d" && d["b"] as? Int == 2)
    #expect(try json(.dugme(basili: false, dugme: 0, x: 0, y: 0))["t"] as? String == "u")
    #expect(try json(.teker(dy: 119.6))["dy"] as? Double == 120)
    #expect(try json(.metin("şğıİçöü"))["s"] as? String == "şğıİçöü")
    let w = try json(.win)
    #expect(w["code"] as? String == "MetaLeft" && w["key"] as? String == "Meta" && w["down"] as? Bool == true)
    let a = try json(.altTab)
    #expect(a["code"] as? String == "Tab" && a["alt"] as? Bool == true)
    #expect(try json(.kes)["t"] as? String == "kes")
}

@Test func acilUzakGelenAyristirma() {
    #expect(AcilUzakGelen(duz: Data([1, 0, 1, 0, 1])) == nil) // JPEG yok
    #expect(AcilUzakGelen(duz: Data([2, 0x7B, 0x7D])) == nil)
    #expect(AcilUzakGelen(duz: Data()) == nil)
    #expect(AcilUzakGelen(duz: Data([1, 0x07, 0x80, 0x04, 0x38, 0xFF])) == .kare(genislik: 1920, yukseklik: 1080, jpeg: Data([0xFF])))
}

@Test func acilUzakTusEslemesi() throws {
    // Turkce harf: Unicode yolu (key tek karakter, ctrl/meta yok) -> host metin olarak yazar.
    let s = try #require(AcilUzakTus.olay(keyCode: 0x29, karakterler: "ş", ctrl: false, alt: false, shift: false, cmd: false, cmdCtrl: true))
    #expect(s.code == "Semicolon" && s.key == "ş" && s.ctrl == false && s.meta == false && s.down == true)
    let buyukI = try #require(AcilUzakTus.olay(keyCode: 0x27, karakterler: "İ", ctrl: false, alt: false, shift: true, cmd: false, cmdCtrl: true))
    #expect(buyukI.key == "İ" && buyukI.shift == true)
    // Cmd+C -> Ctrl+C (anahtar acik); kapaliyken meta.
    let cc = try #require(AcilUzakTus.olay(keyCode: 0x08, karakterler: "c", ctrl: false, alt: false, shift: false, cmd: true, cmdCtrl: true))
    #expect(cc.code == "KeyC" && cc.ctrl == true && cc.meta == false)
    let cm = try #require(AcilUzakTus.olay(keyCode: 0x08, karakterler: "c", ctrl: false, alt: false, shift: false, cmd: true, cmdCtrl: false))
    #expect(cm.ctrl == false && cm.meta == true)
    // Ozel tuslar: key = code (yazdirilamaz karakter).
    let sol = try #require(AcilUzakTus.olay(keyCode: 0x7B, karakterler: "\u{F702}", ctrl: false, alt: false, shift: false, cmd: false, cmdCtrl: true))
    #expect(sol.code == "ArrowLeft" && sol.key == "ArrowLeft")
    #expect(AcilUzakTus.olay(keyCode: 0x24, karakterler: "\r", ctrl: false, alt: false, shift: false, cmd: false, cmdCtrl: true)?.key == "Enter")
    #expect(AcilUzakTus.olay(keyCode: 0x33, karakterler: "\u{7F}", ctrl: false, alt: false, shift: false, cmd: false, cmdCtrl: true)?.code == "Backspace")
    #expect(AcilUzakTus.olay(keyCode: 0x60, karakterler: "\u{F708}", ctrl: false, alt: true, shift: false, cmd: false, cmdCtrl: true)?.code == "F5")
    // Option ile uretilen karakter (Turkce Q: Option+Q = @): Unicode yolu.
    #expect(AcilUzakTus.olay(keyCode: 0x0C, karakterler: "@", ctrl: false, alt: true, shift: false, cmd: false, cmdCtrl: true)?.key == "@")
    // Degistirici tek basina, olu tus, bilinmeyen tus: gonderilmez.
    #expect(AcilUzakTus.olay(keyCode: 0x38, karakterler: "", ctrl: false, alt: false, shift: true, cmd: false, cmdCtrl: true) == nil)
    #expect(AcilUzakTus.olay(keyCode: 0x0E, karakterler: "", ctrl: false, alt: true, shift: false, cmd: false, cmdCtrl: true) == nil)
    #expect(AcilUzakTus.olay(keyCode: 0xFF, karakterler: "x", ctrl: false, alt: false, shift: false, cmd: false, cmdCtrl: true) == nil)
    // Tum kodlar host tablosunda (keymap.go vkTablo) ya da bilinen degistirici olmali.
    let host: Set<String> = Set(["Enter", "NumpadEnter", "Backspace", "Tab", "Escape", "Space", "ArrowLeft", "ArrowUp", "ArrowRight", "ArrowDown",
        "Insert", "Delete", "Home", "End", "PageUp", "PageDown", "MetaLeft", "MetaRight", "ContextMenu", "PrintScreen", "CapsLock",
        "Minus", "Equal", "BracketLeft", "BracketRight", "Backslash", "Semicolon", "Quote", "Comma", "Period", "Slash", "Backquote",
        "IntlBackslash", "NumpadAdd", "NumpadSubtract", "NumpadMultiply", "NumpadDivide", "NumpadDecimal"])
        .union((65...90).map { "Key" + String(UnicodeScalar($0)!) })
        .union((0...9).flatMap { ["Digit\($0)", "Numpad\($0)"] })
        .union((1...12).map { "F\($0)" })
    let bilinmeyen = Set(AcilUzakTus.tablo.values).subtracting(host).subtracting(AcilUzakTus.degistiriciler)
    #expect(bilinmeyen == ["NumLock", "NumpadEqual", "F13"]) // host yok sayar; Unicode yoluyla ya da hic gitmez
}

@Test func acilUzakSigdirma() {
    let r = AcilUzakKare.sigdir(goruntu: CGSize(width: 1920, height: 1080), alan: CGRect(x: 0, y: 0, width: 1000, height: 1000))
    #expect(abs(r.minX) < 0.001 && abs(r.minY - 218.75) < 0.001 && abs(r.width - 1000) < 0.001 && abs(r.height - 562.5) < 0.001)
}

/// Canli uctan uca: ACIL_UZAK_KOD ortam degiskeni verilirse role'ye baglanir, 3 kare cozer, "kes" yollar.
@Test(.enabled(if: ProcessInfo.processInfo.environment["ACIL_UZAK_KOD"] != nil), .timeLimit(.minutes(1)))
func acilUzakCanliUctanUca() async throws {
    let kod = try AcilUzakKod(try #require(ProcessInfo.processInfo.environment["ACIL_UZAK_KOD"]))
    let i = AcilUzakIstemci(kod: kod)
    /// Geri cagirimlar istemcinin seri kuyrugunda: kilit gerekmez.
    final class Durum: @unchecked Sendable { var sayi = 0; var bitti = false }
    let d = Durum()
    let sonuc: (Int, Int, Int) = await withCheckedContinuation { devam in
        i.onKare = { [weak i] w, h, jpeg in
            guard let i, !d.bitti else { return }
            if AcilUzakKare.coz(jpeg) != nil { d.sayi += 1 }
            i.gonder(.onay)
            if d.sayi == 1 { i.gonder(.hareket(x: 0.5, y: 0.5)); i.gonder(.tus(code: "Semicolon", key: "ş")) }
            if d.sayi >= 3 { d.bitti = true; i.kes(); devam.resume(returning: (d.sayi, w, h)) }
        }
        i.baslat()
    }
    #expect(sonuc.0 == 3 && sonuc.1 > 0 && sonuc.2 > 0)
    try await Task.sleep(for: .seconds(1))
}

// MARK: Ses (acil-uzak/PROTOKOL.md "Ses")

@Test func acilUzakSesVeKontrolAyristirma() {
    #expect(AcilUzakGelen(duz: Data([4, 1, 0, 0xFF, 0x7F])) == .ses(Data([1, 0, 0xFF, 0x7F])))
    #expect(AcilUzakGelen(duz: Data([4, 1, 0, 2])) == nil) // tek bayt sayisi
    #expect(AcilUzakGelen(duz: Data([4])) == nil)
    #expect(AcilUzakGelen(duz: Data([4]) + Data(count: 3202)) == nil) // 100 ms ustu
    #expect(AcilUzakGelen(duz: Data([4]) + Data(count: 3200)) != nil)
    #expect(AcilUzakGelen(duz: Data([5]) + Data(#"{"t":"mik","acik":true}"#.utf8)) == .mik(acik: true, hata: nil))
    #expect(AcilUzakGelen(duz: Data([5]) + Data(#"{"t":"mik","acik":false,"hata":"acilamadi"}"#.utf8)) == .mik(acik: false, hata: "acilamadi"))
    #expect(AcilUzakGelen(duz: Data([5]) + Data(#"{"t":"baska"}"#.utf8)) == nil)
    #expect(AcilUzakGelen(duz: Data([9, 1])) == nil) // tanınmayan tur
}

@Test func acilUzakSesDurumJSON() throws {
    let y = AcilUzakGirdi.ses(acik: true, mik: false).yuk()
    let o = try #require(try JSONSerialization.jsonObject(with: y.dropFirst()) as? [String: Any])
    #expect(y.first == 2 && o["t"] as? String == "ses" && o["acik"] as? Bool == true && o["mik"] as? Bool == false && o.count == 3)
    #expect(AcilUzakGirdi.hareket(x: 0, y: 0).atilabilir && AcilUzakGirdi.teker(dy: 1).atilabilir)
    #expect(!AcilUzakGirdi.onay.atilabilir && !AcilUzakGirdi.dugme(basili: true, dugme: 0, x: 0, y: 0).atilabilir && !AcilUzakGirdi.kes.atilabilir)
}

@Test func acilUzakKotaAtilabilirleriSinirlar() {
    var k = AcilUzakKota()
    for i in 0..<56 { let r = k.izin(atilabilir: true, simdi: Double(i) * 0.01); #expect(r) }
    do { let r = k.izin(atilabilir: true, simdi: 0.6); #expect(!r) }          // 57. atilabilir: atilir
    do { let r = k.izin(atilabilir: false, simdi: 0.6); #expect(r) }          // tik / tus her zaman gider
    #expect(k.sayi == 57)
    do { let r = k.izin(atilabilir: true, simdi: 1.0); #expect(!r) }
    do { let r = k.izin(atilabilir: true, simdi: 1.2); #expect(r) }           // eski kayitlar 1 sn sonra duser
    #expect(k.sayi < 56)
}

@Test func acilUzakSesPaketleyici60ms() {
    var p = AcilUzakSesPaketleyici()
    do { let r = p.ekle(Data(count: 1000)); #expect(r.isEmpty) }
    let a = p.ekle(Data(repeating: 1, count: 3000)) // 4000 bayt: 2 paket + 160 artik
    #expect(a.count == 2 && a.allSatisfy { $0.count == 1920 })
    #expect(a[0].prefix(1000) == Data(count: 1000) && a[0].suffix(920) == Data(repeating: 1, count: 920))
    do { let r = p.ekle(Data(count: 1759)); #expect(r.isEmpty) }
    do { let r = p.ekle(Data(count: 1)); #expect(r.count == 1) }
    let f: [Float] = [0, 1, -1, 2, -2, 0.5]
    let d = f.withUnsafeBufferPointer { AcilUzakSesPaketleyici.int16($0) }
    let v = d.withUnsafeBytes { h in (0..<6).map { Int16(littleEndian: h.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) } }
    #expect(v == [0, 32767, -32768, 32767, -32768, 16383])
}

@Test func acilUzakTitresimTamponu() {
    func pcm(_ n: Int, _ v: Int16) -> Data { Data((0..<n).flatMap { _ in withUnsafeBytes(of: v.littleEndian, Array.init) }) }
    func oku(_ t: inout AcilUzakTitresimTamponu, _ n: Int) -> [Int16] {
        var o = [Int16](repeating: -1, count: n); t.oku(n) { o[$0] = $1 }; return o
    }
    var t = AcilUzakTitresimTamponu() // on tampon 1280 ornek (80 ms), en cok 1920 (120 ms)
    t.ekle(pcm(640, 7))
    do { let o = oku(&t, 100); #expect(o == [Int16](repeating: 0, count: 100)) } // on tampon dolmadi: sessizlik
    t.ekle(pcm(640, 7))                                        // 1280: calmaya basla
    do { let o = oku(&t, 100); #expect(o == [Int16](repeating: 7, count: 100)) }
    t.ekle(pcm(640, 8))                                        // 1180 + 640 = 1820 <= 1920
    t.ekle(pcm(640, 9))                                        // 2460 > 1920: atilir
    let (atilan, bekleyen) = (t.atilan, t.bekleyen)
    #expect(atilan == 1 && bekleyen == 1820)
    let son = oku(&t, 2000)                                    // bosalir, kalani sessizlik
    #expect(son[0] == 7 && son[1180] == 8 && son[1819] == 8 && son[1820] == 0)
    t.ekle(pcm(640, 5))                                        // yeniden on tampon bekler
    do { let o = oku(&t, 10); #expect(o == [Int16](repeating: 0, count: 10)) }
}

/// Canli ses: ACIL_UZAK_KOD + ACIL_UZAK_SES verilirse sesi acar, 10 gelen ses paketi (host tonu) ve mik durumu bekler,
/// 5 adet 60 ms paket yollar, sonra "kes".
@Test(.enabled(if: ProcessInfo.processInfo.environment["ACIL_UZAK_SES"] != nil), .timeLimit(.minutes(1)))
func acilUzakCanliSes() async throws {
    let kod = try AcilUzakKod(try #require(ProcessInfo.processInfo.environment["ACIL_UZAK_KOD"]))
    let i = AcilUzakIstemci(kod: kod)
    final class Durum: @unchecked Sendable { var paket = 0; var bayt = 0; var tepe = 0; var mik: Bool?; var bitti = false; var acildi = false }
    let d = Durum()
    let sonuc: (Int, Int, Int, Bool?) = await withCheckedContinuation { devam in
        i.onKare = { [weak i] _, _, _ in
            guard let i, !d.acildi else { i?.gonder(.onay); return }
            d.acildi = true
            i.gonder(.onay)
            i.sesDurumu(acik: true, mik: true)
            for _ in 0..<5 { i.gonderSes(Data(repeating: 0x10, count: AcilUzakSabit.sesPaketBayt)) }
        }
        i.onMik = { acik, _ in d.mik = acik }
        i.onSes = { [weak i] pcm in
            guard let i, !d.bitti else { return }
            d.paket += 1; d.bayt += pcm.count
            pcm.withUnsafeBytes { h in for k in 0..<(pcm.count / 2) { d.tepe = max(d.tepe, abs(Int(Int16(littleEndian: h.loadUnaligned(fromByteOffset: k * 2, as: Int16.self))))) } }
            if d.paket >= 10 { d.bitti = true; i.kes(); devam.resume(returning: (d.paket, d.bayt, d.tepe, d.mik)) }
        }
        i.baslat()
    }
    #expect(sonuc.0 == 10 && sonuc.1 > 0 && sonuc.2 > 1000 && sonuc.3 == true)
    try await Task.sleep(for: .seconds(1))
}
