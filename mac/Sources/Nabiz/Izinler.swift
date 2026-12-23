// Tek izin yardimcisi: Erisilebilirlik, Ekran Kaydi, Tam Disk Erisimi, bildirim.
// Kural (IzinPolitikasi): verilmisse asla istem yok; verilmemisse ve kullanici ilgili ozelligi actiysa
// HAYATI BOYUNCA bir kez kendiliginden istem; sonrasi yalniz ayar satiri ("Izin gerekli · Ac").
// Not: macOS izinleri imzaya baglidir (scripts/paketle.sh sabit Apple Development imzasi kullanir).
import AppKit
import ApplicationServices
import CoreGraphics
import NabizCore

enum Izin: String, CaseIterable {
    case erisilebilirlik, ekranKaydi, tamDisk, bildirim

    /// Sistem Ayarlari > Gizlilik ve Guvenlik alt sayfasi.
    var ayarSayfasi: String {
        switch self {
        case .erisilebilirlik: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .ekranKaydi: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .tamDisk: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        case .bildirim: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        }
    }

    fileprivate var soruldu: String { "izin.soruldu.\(rawValue)" }
}

@MainActor @Observable
final class Izinler {
    static let shared = Izinler()

    private(set) var erisilebilirlik = Izinler.erisilebilirlikOku()
    private(set) var ekranKaydi = CGPreflightScreenCaptureAccess()
    @ObservationIgnored private var sonOkuma: TimeInterval = 0

    /// Erisilebilirlik (CGEvent gonderimi): olay basina degil, en cok saniyede bir sistemden okunur.
    func erisilebilirlikVar() -> Bool {
        let simdi = ProcessInfo.processInfo.systemUptime
        if simdi - sonOkuma >= 1 {
            sonOkuma = simdi
            let y = Self.erisilebilirlikOku()
            if y != erisilebilirlik { erisilebilirlik = y }
        }
        return erisilebilirlik
    }

    func ekranKaydiVar() -> Bool {
        let y = CGPreflightScreenCaptureAccess()
        if y != ekranKaydi { ekranKaydi = y }
        return y
    }

    /// Tam Disk Erisimi: korunan bir dosyayi gercekten acmayi dener (access() TCC'yi gormez).
    func tamDiskVar(deneme dosya: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: dosya) else { return false }
        try? h.close()
        return true
    }

    func yenile() {
        sonOkuma = 0
        _ = erisilebilirlikVar(); _ = ekranKaydiVar()
    }

    func soruldu(_ i: Izin) -> Bool { UserDefaults.standard.bool(forKey: i.soruldu) }

    /// Ozellik kullanildiginda / acildiginda cagrilir. Izin verilmisse ya da daha once sorulduysa HICBIR sey yapmaz.
    func birKezIste(_ i: Izin, verildi: Bool) {
        guard IzinPolitikasi.kendiligindenIstem(verildi: verildi, ozellikAcik: true, dahaOnceSoruldu: soruldu(i)) else { return }
        UserDefaults.standard.set(true, forKey: i.soruldu)
        sistemIstemi(i)
    }

    /// Ayar satirindaki "Ac" dugmesi: kullanici istedi; once sistem istemi (macOS yalniz ilk seferde gosterir), sonra Sistem Ayarlari.
    func ac(_ i: Izin) {
        UserDefaults.standard.set(true, forKey: i.soruldu)
        switch i {
        case .erisilebilirlik:
            // Listeye kaydeder (ilk seferde sistem istemi); verilmediyse ilgili sayfayi ac.
            if !CGRequestPostEventAccess() { ayarlariAc(i) }
        case .ekranKaydi:
            if !CGRequestScreenCaptureAccess() { ayarlariAc(i) }
        case .bildirim:
            if AlertCenter.shared.authorization == .notDetermined { AlertCenter.shared.requestAuthorization() } else { NotifPrompt.openSystemSettings() }
        case .tamDisk:
            ayarlariAc(i)
        }
        yenile()
    }

    func ayarlariAc(_ i: Izin) {
        if let u = URL(string: i.ayarSayfasi) { NSWorkspace.shared.open(u) }
    }

    private func sistemIstemi(_ i: Izin) {
        switch i {
        case .erisilebilirlik:
            // Sistem istemi ("... bu bilgisayari denetlemek istiyor", Sistem Ayarlari'na goturur) ve listeye kayit.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .ekranKaydi:
            _ = CGRequestScreenCaptureAccess()
        case .bildirim:
            if AlertCenter.shared.authorization == .notDetermined { AlertCenter.shared.requestAuthorization() }
        case .tamDisk:
            break   // Sistem istemi yok: yalniz ayar satiri.
        }
        yenile()
    }

    private static func erisilebilirlikOku() -> Bool {
        // Erisilebilirlik izni olay gonderimini de kapsar; PostEvent tek basina da yeterlidir.
        AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }
}
