// Akilli medya tuslari (docs/protokol.md bolum 18.7): Mac'te calma algisi ve medya tusu yakalayici.
// Kararlar NabizCore'da (MedyaYonlendirme.swift). Yalniz sistem tanimli medya tuslari incelenir; hicbir sey gunluge basilmaz.
import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox
import NabizCore

@MainActor
final class MedyaTuslari {
    static let shared = MedyaTuslari()
    /// Mac'in kendi urettigi medya tusu olayinin `eventSourceUserData` isareti ("NABZ").
    static let isaret: Int64 = 0x4E41_425A

    private var yonlendirici = MedyaYonlendirici()
    private var suzgec = CalmaSuzgeci()
    private var bildirici = MacMedyaBildirici()
    private var oturumVardi = false
    /// Uzakta calan es: medya tuslari ona gider.
    private var karsiEs: Data?
    private var okunuyor = false
    private var tap: CFMachPort?
    private var kaynak: CFRunLoopSource?
    private let kuyruk = DispatchQueue(label: "nabiz.medya.ses", qos: .utility)

    private static var simdi: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Gunluk zamanlayicisindan (0,5 sn) ve ayar degisince.
    func yokla() {
        tapGuncelle()
        let oturum = EsYonetici.shared.bagliVar
        if oturum != oturumVardi {
            oturumVardi = oturum
            if !oturum { sifirla() }
        }
        guard oturum, !okunuyor else { return }
        okunuyor = true
        oku(zorla: false)
    }

    /// Ses komutu uygulandiktan sonra hemen yolla.
    func durumYolla() { oku(zorla: true) }

    func karsiDurum(es: Data, caliyor: Bool) {
        // Calmayan baska es, calani golgelemesin.
        if let k = karsiEs, k != es, !caliyor { return }
        karsiEs = es
        yonlendirici.karsiDurum(caliyor: caliyor, simdi: Self.simdi)
    }

    /// Yeni oturum Mac'in guncel medya durumunu alsin.
    func oturumAcildi() { bildirici = MacMedyaBildirici() }

    /// `es` oturumu bitti; `digerVar`: baska bagli es kaliyor.
    func oturumBitti(es: Data, digerVar: Bool) {
        if karsiEs == es { yonlendirici.oturumBitti(); karsiEs = nil }
        if !digerVar { sifirla() }
    }

    private func sifirla() {
        karsiEs = nil
        yonlendirici.oturumBitti()
        yonlendirici.yerelDurum(false)
        suzgec = CalmaSuzgeci()
        bildirici = MacMedyaBildirici()
    }

    func kendiOlayi(_ kod: Int) { yonlendirici.kendiOlayi(kod: kod, simdi: Self.simdi) }

    // MARK: Calma algisi

    private func oku(zorla: Bool) {
        kuyruk.async {
            let o = MacSesOkuyucu.oku()
            DispatchQueue.main.async { MainActor.assumeIsolated { MedyaTuslari.shared.okundu(o, zorla: zorla) } }
        }
    }

    private func okundu(_ o: MacSesOkuyucu.Okuma, zorla: Bool) {
        if !zorla { okunuyor = false }
        guard EsYonetici.shared.bagliVar else { return }
        let calar = suzgec.besle(o.calar, simdi: Self.simdi)
        yonlendirici.yerelDurum(calar)
        // Telefondan medya kontrolu kapaliysa telefon tuslarini buraya yonlendirmesin.
        let izinli = Gunluk.medyaIzin
        if let d = bildirici.yeni(caliyor: izinli && calar, ses: izinli ? o.ses : nil, sessiz: izinli ? o.sessiz : nil,
                                  zorla: zorla, simdi: Self.simdi) {
            EsYonetici.shared.yayinla(.medyaDurum(d))
        }
    }

    // MARK: Tus yakalayici

    /// Izin yoksa kurulmaz ve istem gosterilmez; izin sonradan verilirse kurulur, ayar kapaninca sokulur.
    private func tapGuncelle() {
        let istenen = Gunluk.medyaTus && Izinler.shared.erisilebilirlikVar()
        if !istenen { tapSok(); return }
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let maske = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        guard let yeni = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: maske, callback: medyaTapGeri, userInfo: nil) else { return }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, yeni, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        tap = yeni
        kaynak = src
    }

    private func tapSok() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        if let kaynak { CFRunLoopRemoveSource(CFRunLoopGetMain(), kaynak, .commonModes) }
        CFMachPortInvalidate(t)
        tap = nil
        kaynak = nil
    }

    /// true = olay yutulur. Geri cagri hizli kalmali: ag gonderimi sonraki tura birakilir.
    fileprivate func yakala(_ tur: CGEventType, _ olay: CGEvent) -> Bool {
        if tur == .tapDisabledByTimeout || tur == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard tur.rawValue == UInt32(NSEvent.EventType.systemDefined.rawValue),
              let ns = NSEvent(cgEvent: olay), ns.subtype.rawValue == 8,
              let tus = MedyaTusOlayi.coz(altTur: Int(ns.subtype.rawValue), data1: ns.data1) else { return false }
        let hedef = karsiEs
        let karar = yonlendirici.isle(tus, isaretli: olay.getIntegerValueField(.eventSourceUserData) == Self.isaret,
                                      option: olay.flags.contains(.maskAlternate), acik: Gunluk.medyaTus,
                                      oturum: EsYonetici.shared.bagli(hedef), simdi: Self.simdi)
        switch karar {
        case .gecir: return false
        case .yut: return true
        case .yutVeGonder(let k):
            DispatchQueue.main.async { MainActor.assumeIsolated { EsYonetici.shared.gonder(.medyaKomut(k), es: hedef) } }
            return true
        }
    }
}

/// Yakalayici ana calisma dongusune eklenir; geri cagri ana is parcaciginda gelir.
private func medyaTapGeri(_: CGEventTapProxy, tur: CGEventType, olay: CGEvent,
                          _: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    nonisolated(unsafe) let e = olay
    let yut = MainActor.assumeIsolated { MedyaTuslari.shared.yakala(tur, e) }
    return yut ? nil : Unmanaged.passUnretained(olay)
}

/// Core Audio: ses cikisi veren baska surec var mi, cikis sesi ve sessiz durumu.
private enum MacSesOkuyucu {
    struct Okuma: Sendable {
        var calar: Bool
        var ses: Int?
        var sessiz: Bool?
    }

    static func oku() -> Okuma {
        let aygit = deger(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                          ilk: AudioObjectID(kAudioObjectUnknown)).flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
        let ses = aygit.flatMap {
            deger($0, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, ilk: Float32(0))
        }.map { Int(($0 * 100).rounded()) }
        let sessiz = aygit.flatMap { deger($0, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, ilk: UInt32(0)) }.map { $0 != 0 }
        // Surec nesneleri yoksa (eski macOS 14 surumleri): varsayilan cikis aygiti calisiyor mu.
        let calar: Bool
        if let c = surecCikisi() {
            calar = c
        } else {
            calar = (aygit.flatMap { deger($0, kAudioDevicePropertyDeviceIsRunningSomewhere, ilk: UInt32(0)) } ?? 0) != 0
        }
        return Okuma(calar: calar, ses: ses, sessiz: sessiz)
    }

    private static func surecCikisi() -> Bool? {
        var adres = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                               mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let sistem = AudioObjectID(kAudioObjectSystemObject)
        var boyut: UInt32 = 0
        guard AudioObjectHasProperty(sistem, &adres),
              AudioObjectGetPropertyDataSize(sistem, &adres, 0, nil, &boyut) == noErr else { return nil }
        var liste = [AudioObjectID](repeating: 0, count: Int(boyut) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sistem, &adres, 0, nil, &boyut, &liste) == noErr else { return nil }
        let kendim = getpid()
        return liste.prefix(Int(boyut) / MemoryLayout<AudioObjectID>.size).contains { s in
            (deger(s, kAudioProcessPropertyIsRunningOutput, ilk: UInt32(0)) ?? 0) != 0
                && deger(s, kAudioProcessPropertyPID, ilk: pid_t(0)) != kendim
        }
    }

    private static func deger<T: BitwiseCopyable>(_ nesne: AudioObjectID, _ secici: AudioObjectPropertySelector,
                                                  _ kapsam: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                                  ilk: T) -> T? {
        var adres = AudioObjectPropertyAddress(mSelector: secici, mScope: kapsam, mElement: kAudioObjectPropertyElementMain)
        var v = ilk
        var boyut = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(nesne, &adres),
              AudioObjectGetPropertyData(nesne, &adres, 0, nil, &boyut, &v) == noErr else { return nil }
        return v
    }
}

/// Ayarlar > Medya: ayar acik ama izin yoksa aciklama ve "Ac" dugmesi (kendiliginden istem yok).
struct MedyaTusIzinSatiri: View {
    @AppStorage(SettingsKey.medyaTus) private var on = true
    var izinler = Izinler.shared

    var body: some View {
        Group {
            if on && !izinler.erisilebilirlik {
                VStack(alignment: .leading, spacing: 4) {
                    IzinDurumSatiri(ad: String(localized: "Erişilebilirlik"), verildi: false) { Izinler.shared.ac(.erisilebilirlik) }
                    Text("Erişilebilirlik izni olmadan tuşlar yalnız bu Mac'i yönetir.")
                        .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 34)
                }
            }
        }
        .onAppear { Izinler.shared.yenile() }
    }
}
