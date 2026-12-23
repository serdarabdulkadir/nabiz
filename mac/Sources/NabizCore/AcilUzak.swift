import Foundation
import CryptoKit
import ImageIO

// Acil uzak masaustu izleyicisi (acil-uzak/izle.html'in yerel karsiligi): saf kisim. Ag yok.
// Host: acil-uzak/main.go. Kod = "<oda>.<base64url 32 bayt anahtar>". Role: wss://.../ws/<oda>?r=g (misafir).
// Sifreli yuk: nonce(12) || AES-256-GCM sifreli metin || etiket(16). Duz yuk ilk bayti tur:
// 1 = kare (genislik uint16 BE + yukseklik uint16 BE + JPEG), 2 = girdi JSON (misafir -> host), 3 = bilgi metni,
// 4 = ses (PCM 16 kHz mono int16 LE, iki yon), 5 = host kontrol JSON ({"t":"mik","acik"}). Ayrinti: acil-uzak/PROTOKOL.md.
// Misafir role'ye basliksiz yollar; role host'tan gelen cerceveden 4 baytlik hedefi sokup iletir.

public enum AcilUzakSabit {
    public static let role = "wss://nabiz.nabiz-bulut-oda.workers.dev/ws/"
    public static let pingAraligi: TimeInterval = 20
    public static let yenidenBaglan: TimeInterval = 2
    /// Role misafir basina 64 mesaj/sn: fare hareketi ~25/sn, tekerlek ~10/sn.
    public static let hareketAraligi: TimeInterval = 0.04
    public static let tekerAraligi: TimeInterval = 0.1
    /// Tus tekrari en sik 70 ms'de bir (izle.html ile ayni).
    public static let tekrarAraligi: TimeInterval = 0.07
    /// Atilabilir mesajlar (ses, fare hareketi, teker) son 1 sn'de bu sayiya ulasinca gonderilmez; tik / tus hic atilmaz.
    public static let kotaSiniri = 56
    public static let sesHizi: Double = 16000
    /// Izleyici paketi: 960 ornek = 60 ms = 1920 bayt (~17/sn).
    public static let sesPaketBayt = 1920
    /// Gelen paket en cok 3200 bayt (100 ms); asan atilir.
    public static let sesMaksBayt = 3200
    /// Titresim tamponu: bosalinca ~80 ms biriktirip cal, ~120 ms ustu birikirse paketi at.
    public static let onTamponBayt = 2560
    public static let titresimMaksBayt = 3840
}

public enum AcilUzakKodHata: Error, Equatable, Sendable { case bicim, anahtar }

/// Baglanti kodu. Yalniz bellekte tutulur; diske / loga yazilmaz.
public struct AcilUzakKod: Sendable {
    public let oda: String
    public let anahtar: SymmetricKey

    public init(_ metin: String) throws {
        let kod = String(metin.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        let p = kod.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 2, (22...64).contains(p[0].count),
              p[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { throw AcilUzakKodHata.bicim }
        guard let ham = EslesQR.base64urlCoz(String(p[1])), ham.count == 32 else { throw AcilUzakKodHata.anahtar }
        oda = String(p[0])
        anahtar = SymmetricKey(data: ham)
    }

    public var url: URL { URL(string: AcilUzakSabit.role + oda + "?r=g")! }
}

public enum AcilUzakKripto {
    /// nonce || sifreli || etiket (Go `aead.Seal(nonce, nonce, duz, nil)` ile ayni).
    public static func sifrele(_ duz: Data, anahtar: SymmetricKey, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Data {
        guard let c = try AES.GCM.seal(duz, using: anahtar, nonce: nonce).combined else { throw AcilUzakKodHata.anahtar }
        return c
    }

    /// Kisa ya da yanlis anahtarli cerceve: nil (yok sayilir).
    public static func coz(_ v: Data, anahtar: SymmetricKey) -> Data? {
        guard v.count >= 12 + 16 + 1, let kutu = try? AES.GCM.SealedBox(combined: v) else { return nil }
        return try? AES.GCM.open(kutu, using: anahtar)
    }
}

/// Host'tan gelen, sifresi cozulmus yuk.
public enum AcilUzakGelen: Equatable, Sendable {
    case kare(genislik: Int, yukseklik: Int, jpeg: Data)
    case bilgi(String)
    /// Gecerli PCM (cift, 2...3200 bayt).
    case ses(Data)
    /// Host mikrofon durumu (tur 5 `{"t":"mik","acik",["hata"]}`).
    case mik(acik: Bool, hata: String?)

    public init?(duz: Data) {
        let d = Data(duz)
        guard let tur = d.first else { return nil }
        switch tur {
        case 1:
            guard d.count >= 6 else { return nil }
            let b = [UInt8](d.prefix(5))
            self = .kare(genislik: Int(b[1]) << 8 | Int(b[2]), yukseklik: Int(b[3]) << 8 | Int(b[4]), jpeg: d.dropFirst(5))
        case 3:
            self = .bilgi(String(decoding: d.dropFirst(), as: UTF8.self))
        case 4:
            let pcm = d.dropFirst()
            guard pcm.count >= 2, pcm.count <= AcilUzakSabit.sesMaksBayt, pcm.count % 2 == 0 else { return nil }
            self = .ses(Data(pcm))
        case 5:
            guard let o = try? JSONSerialization.jsonObject(with: d.dropFirst()) as? [String: Any],
                  o["t"] as? String == "mik", let acik = o["acik"] as? Bool else { return nil }
            self = .mik(acik: acik, hata: o["hata"] as? String)
        default:
            return nil
        }
    }
}

/// Misafirden host'a giden olay (acil-uzak/keymap.go `Olay`). nil alanlar JSON'a yazilmaz.
public struct AcilUzakGirdi: Encodable, Equatable, Sendable {
    public var t: String
    public var x: Double?
    public var y: Double?
    public var b: Int?
    public var dy: Double?
    public var code: String?
    public var key: String?
    public var down: Bool?
    public var ctrl: Bool?
    public var alt: Bool?
    public var shift: Bool?
    public var meta: Bool?
    public var s: String?
    public var acik: Bool?
    public var mik: Bool?

    public init(t: String) { self.t = t }

    public static let merhaba = AcilUzakGirdi(t: "merhaba")
    /// Kare onayi (host ucusta sayacini dusurur).
    public static let onay = AcilUzakGirdi(t: "a")
    public static let kes = AcilUzakGirdi(t: "kes")

    public static func hareket(x: Double, y: Double) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: "m"); g.x = sinirla(x); g.y = sinirla(y); return g
    }

    /// dugme: 0 sol, 1 orta, 2 sag (tarayici MouseEvent.button).
    public static func dugme(basili: Bool, dugme: Int, x: Double, y: Double) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: basili ? "d" : "u"); g.b = dugme; g.x = sinirla(x); g.y = sinirla(y); return g
    }

    /// dy: tarayici WheelEvent.deltaY (piksel; arti = asagi).
    public static func teker(dy: Double) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: "w"); g.dy = dy.rounded(); return g
    }

    public static func metin(_ s: String) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: "txt"); g.s = s; return g
    }

    public static func tus(code: String, key: String, ctrl: Bool = false, alt: Bool = false, shift: Bool = false, meta: Bool = false) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: "k")
        g.code = code; g.key = key; g.down = true
        g.ctrl = ctrl; g.alt = alt; g.shift = shift; g.meta = meta
        return g
    }

    /// Sesli konusma durumu: acik = gelen sesi caliyor, mik = mikrofonu acik.
    public static func ses(acik: Bool, mik: Bool) -> AcilUzakGirdi {
        var g = AcilUzakGirdi(t: "ses"); g.acik = acik; g.mik = mik; return g
    }

    /// Kota disi birakilabilir mi (fare hareketi, teker).
    public var atilabilir: Bool { t == "m" || t == "w" }

    /// izle.html "Win" ve "Alt+Tab" dugmeleri.
    public static var win: AcilUzakGirdi { var g = AcilUzakGirdi(t: "k"); g.code = "MetaLeft"; g.key = "Meta"; g.down = true; return g }
    public static var altTab: AcilUzakGirdi { var g = AcilUzakGirdi(t: "k"); g.code = "Tab"; g.key = "Tab"; g.down = true; g.alt = true; return g }

    /// Duz yuk: 2 || JSON.
    public func yuk() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Data([2]) + ((try? e.encode(self)) ?? Data("{}".utf8))
    }

    private static func sinirla(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }
}

/// Mac sanal tus kodu (kVK_*) -> KeyboardEvent.code (acil-uzak/keymap.go `vkTablo` adlari).
public enum AcilUzakTus {
    public static let tablo: [UInt16: String] = [
        0x00: "KeyA", 0x01: "KeyS", 0x02: "KeyD", 0x03: "KeyF", 0x04: "KeyH", 0x05: "KeyG", 0x06: "KeyZ", 0x07: "KeyX",
        0x08: "KeyC", 0x09: "KeyV", 0x0A: "IntlBackslash", 0x0B: "KeyB", 0x0C: "KeyQ", 0x0D: "KeyW", 0x0E: "KeyE", 0x0F: "KeyR",
        0x10: "KeyY", 0x11: "KeyT", 0x12: "Digit1", 0x13: "Digit2", 0x14: "Digit3", 0x15: "Digit4", 0x16: "Digit6", 0x17: "Digit5",
        0x18: "Equal", 0x19: "Digit9", 0x1A: "Digit7", 0x1B: "Minus", 0x1C: "Digit8", 0x1D: "Digit0", 0x1E: "BracketRight", 0x1F: "KeyO",
        0x20: "KeyU", 0x21: "BracketLeft", 0x22: "KeyI", 0x23: "KeyP", 0x24: "Enter", 0x25: "KeyL", 0x26: "KeyJ", 0x27: "Quote",
        0x28: "KeyK", 0x29: "Semicolon", 0x2A: "Backslash", 0x2B: "Comma", 0x2C: "Slash", 0x2D: "KeyN", 0x2E: "KeyM", 0x2F: "Period",
        0x30: "Tab", 0x31: "Space", 0x32: "Backquote", 0x33: "Backspace", 0x35: "Escape",
        0x36: "MetaRight", 0x37: "MetaLeft", 0x38: "ShiftLeft", 0x39: "CapsLock", 0x3A: "AltLeft", 0x3B: "ControlLeft",
        0x3C: "ShiftRight", 0x3D: "AltRight", 0x3E: "ControlRight", 0x3F: "Fn",
        0x41: "NumpadDecimal", 0x43: "NumpadMultiply", 0x45: "NumpadAdd", 0x47: "NumLock", 0x4B: "NumpadDivide",
        0x4C: "NumpadEnter", 0x4E: "NumpadSubtract", 0x51: "NumpadEqual",
        0x52: "Numpad0", 0x53: "Numpad1", 0x54: "Numpad2", 0x55: "Numpad3", 0x56: "Numpad4", 0x57: "Numpad5",
        0x58: "Numpad6", 0x59: "Numpad7", 0x5B: "Numpad8", 0x5C: "Numpad9",
        0x60: "F5", 0x61: "F6", 0x62: "F7", 0x63: "F3", 0x64: "F8", 0x65: "F9", 0x67: "F11", 0x69: "F13", 0x6D: "F10",
        0x6E: "ContextMenu", 0x6F: "F12", 0x72: "Insert", 0x73: "Home", 0x74: "PageUp", 0x75: "Delete", 0x76: "F4",
        0x77: "End", 0x78: "F2", 0x79: "PageDown", 0x7A: "F1", 0x7B: "ArrowLeft", 0x7C: "ArrowRight", 0x7D: "ArrowDown", 0x7E: "ArrowUp",
    ]

    /// izle.html `DEGISTIRICI`: tek basina gonderilmez.
    public static let degistiriciler: Set<String> = [
        "ShiftLeft", "ShiftRight", "ControlLeft", "ControlRight", "AltLeft", "AltRight", "MetaLeft", "MetaRight", "CapsLock", "Fn",
    ]

    /// Tus basisini host olayina cevirir. karakterler = NSEvent.characters (Option dahil; Turkce harfler burada gelir).
    /// cmdCtrl: Cmd, Ctrl olarak gider (izle.html "Cmd = Ctrl"). Bilinmeyen tus, degistirici ya da olu tus: nil.
    public static func olay(keyCode: UInt16, karakterler: String?, ctrl: Bool, alt: Bool, shift: Bool, cmd: Bool, cmdCtrl: Bool) -> AcilUzakGirdi? {
        guard let code = tablo[keyCode], !degistiriciler.contains(code) else { return nil }
        let k = karakterler ?? ""
        // Olu tus (Option+e gibi bilesim baslangici): karakter yok, gonderme.
        if k.isEmpty, yazdirilabilirTus(code) { return nil }
        let key = yazdirilabilir(k) ? k : code
        return .tus(code: code, key: key, ctrl: ctrl || (cmdCtrl && cmd), alt: alt, shift: shift, meta: cmdCtrl ? false : cmd)
    }

    /// Tek, kontrol olmayan, ozel kullanim alaninda (NSF1FunctionKey vb. 0xF700-0xF8FF) olmayan karakter.
    public static func yazdirilabilir(_ s: String) -> Bool {
        let u = Array(s.unicodeScalars)
        guard s.count == 1, let ilk = u.first else { return false }
        if ilk.value < 0x20 || ilk.value == 0x7F || (0xF700...0xF8FF).contains(ilk.value) { return false }
        return !ilk.properties.generalCategory.isControl
    }

    private static func yazdirilabilirTus(_ code: String) -> Bool {
        code.hasPrefix("Key") || code.hasPrefix("Digit") || ["Minus", "Equal", "BracketLeft", "BracketRight", "Backslash", "Semicolon",
                                                             "Quote", "Comma", "Period", "Slash", "Backquote", "IntlBackslash"].contains(code)
    }
}

private extension Unicode.GeneralCategory {
    var isControl: Bool { self == .control || self == .format || self == .surrogate || self == .unassigned || self == .privateUse }
}

public enum AcilUzakKare {
    /// JPEG -> CGImage; ana is parcaciginda cagirma.
    public static func coz(_ jpeg: Data) -> CGImage? {
        guard let kaynak = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(kaynak, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Goruntunun alana oran korunarak sigdirildigi dikdortgen (ortalanmis).
    public static func sigdir(goruntu: CGSize, alan: CGRect) -> CGRect {
        guard goruntu.width > 0, goruntu.height > 0, alan.width > 0, alan.height > 0 else { return alan }
        let o = min(alan.width / goruntu.width, alan.height / goruntu.height)
        let w = goruntu.width * o, h = goruntu.height * o
        return CGRect(x: alan.minX + (alan.width - w) / 2, y: alan.minY + (alan.height - h) / 2, width: w, height: h)
    }
}
