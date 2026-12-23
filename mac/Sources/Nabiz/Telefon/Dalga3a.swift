// Kumanda alicisi ve belge tarama (docs/protokol.md bolum 22.2, 22.3). Kamera: Kamera.swift.
import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI
import NabizCore

extension SettingsKey {
    static let kumandaOn = "kumanda.on"           // Telefondan kumandaya izin ver, varsayilan KAPALI
    static let kumandaUzak = "kumanda.uzak"       // Uzaktan (internet uzerinden) kumandaya izin ver, varsayilan KAPALI
    static let taraOnizleme = "tara.onizleme"     // Taranan belgeyi Onizleme'de ac, varsayilan ACIK
}

// MARK: Kumanda (22.3)

/// Telefondan gelen kumanda mesajlarini CGEvent olarak uygular. Karar mantigi NabizCore KumandaMotor'da
/// (birim testli); bu sinif yalniz sistem ortamidir (izin, imlec, ekran, CGEvent gonderimi).
@MainActor @Observable
final class KumandaAlici: KumandaOrtam {
    static let shared = KumandaAlici()

    @ObservationIgnored private var motor = KumandaMotor()
    @ObservationIgnored private var sonBildirilen: [Data: Bool] = [:]
    /// Oturumu acik esler.
    @ObservationIgnored private var acikEsler: Set<Data> = []
    /// Mesaji islenen es (motor `ayarAcik`i bunun icin okur) ve son kumanda eden es.
    @ObservationIgnored private var isleyen: Data?
    @ObservationIgnored private var surucu: Data?
    @ObservationIgnored private var izleme: Task<Void, Never>?
    @ObservationIgnored private var izinsizLoglandi = false
    /// Tum olaylar ayni kaynaktan: HID sistem durumu (gercek fare / klavye ile tutarli bayrak ve konum).
    @ObservationIgnored private let kaynak = CGEventSource(stateID: .hidSystemState)

    var erisilebilirlik: Bool { Izinler.shared.erisilebilirlik }
    /// Kullanici gostergeden "Kes" dedi: o esin oturumu boyunca kumanda kapali.
    @ObservationIgnored private var kesilenler: Set<Data> = []

    /// Ayarlar + oturum (uzak mi) + kesme + Mac kilidi; kural NabizCore KumandaKarar'da (birim testli).
    private func karar(_ es: Data?) -> KumandaKarar {
        let d = UserDefaults.standard
        return KumandaKarar.karar(ayar: d.object(forKey: SettingsKey.kumandaOn) as? Bool,
                                  uzakAyar: d.object(forKey: SettingsKey.kumandaUzak) as? Bool,
                                  uzak: EsYonetici.shared.oturum(es)?.remote ?? false, kesildi: es.map(kesilenler.contains) ?? false,
                                  kilitli: MacStateMonitor.shared.locked)
    }
    /// Motor yalniz `.izinli` iken olay uygular (Mac kilitliyken fare / klavye / mutlak yok sayilir).
    var ayarAcik: Bool { karar(isleyen ?? PhoneModel.shared.es) == .izinli }
    /// Telefona bildirilen deger: erisilebilirlik izni VE karar (kilit haric; telefon kilidi mac.state ile bilir).
    private func kullanilabilir(_ es: Data) -> Bool { erisilebilirlik && karar(es).bildirilir }

    /// Oturum kurulunca: durum yollanir, izin / ayar degisimi 3 sn'de bir izlenir.
    func oturumAcildi(es: Data) {
        acikEsler.insert(es)
        sonBildirilen[es] = nil
        kesilenler.remove(es)
        guncelle()
        izleme?.cancel()
        izleme = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.guncelle()
            }
        }
    }

    func oturumKapandi(es: Data) {
        acikEsler.remove(es)
        sonBildirilen[es] = nil
        kesilenler.remove(es)
        if acikEsler.isEmpty { izleme?.cancel(); izleme = nil }
        if surucu == nil || surucu == es { surucu = nil; motor.birak(ortam: self) }
    }

    /// Gostergedeki "Kes": o esin bu oturumu icin kumandayi kapatir, ona `kumanda.durum izin:false` gider.
    func kes(es: Data) {
        kesilenler.insert(es)
        motor.birak(ortam: self)
        guncelle()
    }

    func guncelle() {
        _ = Izinler.shared.erisilebilirlikVar()
        for es in acikEsler {
            let k = kullanilabilir(es)
            guard k != sonBildirilen[es], EsYonetici.shared.bagli(es) else { continue }
            sonBildirilen[es] = k
            EsYonetici.shared.gonder(.kumandaDurum(izin: k), es: es)
        }
    }

    /// Ayar satiri / karo dugmesi.
    func izinIste() { Izinler.shared.ac(.erisilebilirlik) }

    func isle(_ m: PeerMessage, es: Data) {
        isleyen = es
        defer { isleyen = nil }
        let sonuc = motor.isle(m, ortam: self)
        if sonuc == .izinYok, !izinsizLoglandi {
            izinsizLoglandi = true
            NSLog("Nabiz kumanda: Erisilebilirlik izni yok (AXIsProcessTrusted=false); mesajlar yok sayiliyor. bundle=%@", Bundle.main.bundlePath)
        }
        if sonuc == .islendi { izinsizLoglandi = false; surucu = es; UzakGosterge.shared.olay(.kumanda, es: es) }
        if sonuc == .izinYok || sonuc == .ayarKapali { guncelle() }
    }

    // MARK: KumandaOrtam

    func izinVar() -> Bool { Izinler.shared.erisilebilirlikVar() }

    func izinGerekli() {
        // Kullanici kumandayi kullaniyor: izin hic sorulmadiysa bir kez sistem istemi; sonrasi yalniz ayar satiri.
        Izinler.shared.birKezIste(.erisilebilirlik, verildi: false)
    }

    func imlec() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    func tumEkranlar() -> CGRect {
        var n: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &n)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        CGGetActiveDisplayList(n, &ids, &n)
        return ids.reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
    }

    func anaEkran() -> CGRect { CGDisplayBounds(CGMainDisplayID()) }

    func dogalKaydirma() -> Bool {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["com.apple.swipescrolldirection"] as? Bool ?? true
    }

    func simdi() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    func gonder(_ olay: KumandaOlay) {
        switch olay {
        case .fare(let tur, let tus, let nokta, let sayi, let dx, let dy):
            let k = Self.turler(tus)
            let t: CGEventType = switch tur {
            case .tasi: .mouseMoved
            case .asagi: k.asagi
            case .yukari: k.yukari
            case .surukle: k.surukle
            }
            guard let e = CGEvent(mouseEventSource: kaynak, mouseType: t, mouseCursorPosition: nokta, mouseButton: k.dugme) else { return }
            if tur == .asagi || tur == .yukari { e.setIntegerValueField(.mouseEventClickState, value: Int64(sayi)) }
            if dx != 0 || dy != 0 {
                e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
                e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
            }
            e.post(tap: .cghidEventTap)
        case .kaydir(let dx, let dy):
            CGEvent(scrollWheelEvent2Source: kaynak, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
        case .metin(let parca):
            for asagi in [true, false] {
                let e = CGEvent(keyboardEventSource: kaynak, virtualKey: 0, keyDown: asagi)
                parca.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
                e?.post(tap: .cghidEventTap)
            }
        case .tus(let kod, let bayrak):
            for asagi in [true, false] {
                let e = CGEvent(keyboardEventSource: kaynak, virtualKey: CGKeyCode(kod), keyDown: asagi)
                e?.flags = CGEventFlags(rawValue: bayrak)
                e?.post(tap: .cghidEventTap)
            }
        }
    }

    private static func turler(_ t: KumandaTus) -> (asagi: CGEventType, yukari: CGEventType, surukle: CGEventType, dugme: CGMouseButton) {
        switch t {
        case .sol: (.leftMouseDown, .leftMouseUp, .leftMouseDragged, .left)
        case .sag: (.rightMouseDown, .rightMouseUp, .rightMouseDragged, .right)
        case .orta: (.otherMouseDown, .otherMouseUp, .otherMouseDragged, .center)
        }
    }
}

/// Ayarlar > Kumanda satiri: ayar acik ama izin yoksa "Izin gerekli · Ac" (kendiliginden istem yok).
struct KumandaIzinSatiri: View {
    @AppStorage(SettingsKey.kumandaOn) private var on = true
    var izinler = Izinler.shared

    var body: some View {
        Group {
            if on {
                IzinDurumSatiri(ad: String(localized: "Erişilebilirlik"), verildi: izinler.erisilebilirlik) { Izinler.shared.ac(.erisilebilirlik) }
            }
        }
        .onAppear { Izinler.shared.yenile() }
        // Kullanici ayari acinca: izin yoksa ve hic sorulmadiysa bir kez sistem istemi.
        .onChange(of: on) { _, acik in if acik { Izinler.shared.birKezIste(.erisilebilirlik, verildi: Izinler.shared.erisilebilirlikVar()) } }
    }
}

// MARK: Belge tarama (22.2)

@MainActor @Observable
final class TaraModel {
    static let shared = TaraModel()
    static let istekPenceresi: TimeInterval = 10 * 60

    private(set) var istekAni: Date?
    /// Istegin gittigi es; baska esin teklifi / dosyasi sayilmaz.
    @ObservationIgnored private var hedef: Data?

    var bekliyor: Bool { istekAni.map { Date().timeIntervalSince($0) < Self.istekPenceresi } ?? false }

    func iste() {
        guard PhoneModel.shared.link == .bagli else { return }
        istekAni = Date()
        hedef = PhoneModel.shared.es
        EsYonetici.shared.gonder(.taraIste, es: hedef)
    }

    /// Mac istediyse `oto:"istek"` teklifi sormadan kabul edilir (PDF / resim).
    func teklifBekleniyor(_ t: AktarTeklif, es: Data) -> Bool {
        es == hedef && bekliyor && t.dosyalar.allSatisfy { $0.tur == "application/pdf" || $0.tur.hasPrefix("image/") }
    }

    /// Istenen tarama geldi: istek kapanir, PDF icin "Ac" eylemli bildirim; ayar aciksa PDF Onizleme'de de acilir.
    func alindi(_ urls: [URL], es: Data?) {
        guard es == hedef else { return }
        guard bekliyor else { return }
        istekAni = nil
        let pdf = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdf.isEmpty else { return }
        AlertCenter.shared.taraNotify(pdf)
        let ac = UserDefaults.standard.object(forKey: SettingsKey.taraOnizleme) as? Bool ?? true
        guard ac else { return }
        Self.ac(pdf)
    }

    /// PDF'leri Onizleme'de (yoksa varsayilan uygulamada) acar; bildirimin "Ac" eylemi de bunu kullanir.
    static func ac(_ pdf: [URL]) {
        guard !pdf.isEmpty else { return }
        let c = NSWorkspace.OpenConfiguration()
        if let p = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open(pdf, withApplicationAt: p, configuration: c)
        } else {
            pdf.forEach { NSWorkspace.shared.open($0) }
        }
    }

    func sifirla(es: Data) { if es == hedef { istekAni = nil; hedef = nil } }
}
