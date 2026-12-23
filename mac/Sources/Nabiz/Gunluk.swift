// Gunluk kolayliklar (docs/protokol.md bolum 18): ortak pano, link, ekran goruntusu izleme, medya komutlari.
// Icerik diske yazilmaz, gunluge basilmaz.
import SwiftUI
import AppKit
import CoreServices
import NabizCore

extension SettingsKey {
    static let panoOn = "gunluk.pano"                 // ortak pano, varsayilan ACIK
    static let linkOn = "gunluk.link"                 // gelen linki ac / link gonder, varsayilan ACIK
    static let ekranGonder = "gunluk.ekranGonder"     // ekran goruntulerini telefona gonder, varsayilan KAPALI
    static let ekranOto = "gunluk.ekranOto"           // gelen ekran goruntusunu sormadan kaydet, varsayilan ACIK
    static let medyaIzin = "gunluk.medyaIzin"         // telefondan medya kontrolune izin, varsayilan ACIK
    static let medyaTus = "gunluk.medyaTus"           // medya tuslari calan cihazi yonetsin (18.7), varsayilan ACIK
}

@MainActor
final class Gunluk {
    static let shared = Gunluk()

    private static func on(_ key: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? def }
    static var panoOn: Bool { on(SettingsKey.panoOn, true) }
    static var linkOn: Bool { on(SettingsKey.linkOn, true) }
    static var ekranGonder: Bool { on(SettingsKey.ekranGonder, false) }
    static var ekranOto: Bool { on(SettingsKey.ekranOto, true) }
    static var medyaIzin: Bool { on(SettingsKey.medyaIzin, true) }
    static var medyaTus: Bool { on(SettingsKey.medyaTus, true) }

    private var started = false
    private var timer: Timer?
    private var changeCount = NSPasteboard.general.changeCount
    private var geriYansima = PanoGeriYansima()
    private var ekranKaynak: DispatchSourceFileSystemObject?
    private var ekranKlasor: URL?
    private var ekranBilinen: Set<String> = []

    func start() {
        guard !started else { return }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { Gunluk.shared.panoYokla(); MedyaTuslari.shared.yokla() }
        }
        ayarDegisti()
    }

    /// UserDefaults degisince: ekran izleyiciyi ac/kapat/klasor degistiyse yeniden kur.
    func ayarDegisti() {
        guard started else { return }
        MedyaTuslari.shared.yokla()
        guard Self.ekranGonder else { ekranDurdur(); return }
        let k = Self.ekranKlasoru()
        if ekranKaynak == nil || ekranKlasor != k { ekranBaslat(k) }
    }

    private func hata(_ kod: String, _ mesaj: String? = nil, es: Data) {
        EsYonetici.shared.gonder(.error(PeerError(kod: kod, mesaj: mesaj)), es: es)
    }

    // MARK: Ortak pano (18.1)

    private func panoYokla() {
        let pb = NSPasteboard.general
        guard pb.changeCount != changeCount else { return }
        changeCount = pb.changeCount
        guard Self.panoOn, EsYonetici.shared.bagliVar else { return }
        guard PanoFiltre.gonderilebilir(turler: (pb.types ?? []).map(\.rawValue)) else { return }
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        var mesaj: PanoMesaj?
        if let s = pb.string(forType: .string), !s.isEmpty {
            mesaj = PanoMesaj.metin(s, ts: ts)
        } else if let png = Self.panoPNG(pb) {
            mesaj = PanoMesaj.resim(png: png, ts: ts)
        }
        guard let m = mesaj, let ozet = m.ozet, geriYansima.gonder(ozet: ozet, simdi: Date().timeIntervalSince1970) else { return }
        EsYonetici.shared.yayinla(.pano(m))   // yalniz yerel kopya; esten gelen iletilmez
    }

    private static func panoPNG(_ pb: NSPasteboard) -> Data? {
        if let d = pb.data(forType: .png) { return d }
        guard let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    func panoGeldi(_ p: PanoMesaj, es: Data) {
        guard Self.panoOn else { hata("kapali", "pano", es: es); return }
        guard p.gecerli, let ozet = p.ozet else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        switch p.tur {
        case .metin: pb.setString(p.metin ?? "", forType: .string)
        case .resim: if let d = p.resim.flatMap({ Data(base64Encoded: $0) }) { pb.setData(d, forType: .png) }
        }
        geriYansima.yazildi(ozet: ozet, simdi: Date().timeIntervalSince1970)
        changeCount = pb.changeCount   // kendi yazdigimiz degisim yeniden okunmasin
    }

    // MARK: Link (18.2)

    func linkGeldi(_ s: String, es: Data) {
        guard Self.linkOn else { hata("kapali", "link", es: es); return }
        guard let u = LinkDogrula.url(s) else { hata("gecersiz", "link", es: es); return }
        NSWorkspace.shared.open(u)
    }

    /// Mac -> telefon. Basarili gonderimde true; degilse kullaniciya kisa uyari.
    @discardableResult
    func linkGonder(_ s: String) -> Bool {
        guard Self.linkOn else { AktarModel.shared.externalNotice(String(localized: "Link gönderme kapalı. Ayarlar > Telefon.")); return false }
        guard let u = LinkDogrula.url(s) else { AktarModel.shared.externalNotice(String(localized: "Geçerli bir http/https bağlantısı değil")); return false }
        let es = PhoneModel.shared.es   // arayuz eylemi: secili es
        guard EsYonetici.shared.bagli(es) else { AktarModel.shared.externalNotice(String(localized: "Telefon bağlı değil")); return false }
        EsYonetici.shared.gonder(.linkAc(url: u.absoluteString), es: es)
        AktarModel.shared.externalNotice(String(localized: "Telefona gönderildi"))
        return true
    }

    // MARK: Ekran goruntusu (18.3)

    static func ekranKlasoru() -> URL {
        if let p = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !p.isEmpty {
            let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath, isDirectory: true)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Desktop", isDirectory: true)
    }

    private func isimler(_ k: URL) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: k.path)) ?? []).filter { !$0.hasPrefix(".") })
    }

    private func ekranBaslat(_ k: URL) {
        ekranDurdur()
        let fd = open(k.path, O_EVTONLY)
        guard fd >= 0 else { return }
        ekranKlasor = k
        ekranBilinen = isimler(k)
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        src.setEventHandler { MainActor.assumeIsolated { Gunluk.shared.ekranTara() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        ekranKaynak = src
    }

    private func ekranDurdur() {
        ekranKaynak?.cancel(); ekranKaynak = nil; ekranKlasor = nil; ekranBilinen = []
    }

    private func ekranTara() {
        guard let k = ekranKlasor else { return }
        let simdi = isimler(k)
        let yeni = simdi.subtracting(ekranBilinen)
        ekranBilinen = simdi
        for ad in yeni {
            let url = k.appendingPathComponent(ad)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))   // macOS dosyayi yazip yeniden adlandirirken bekle
                Gunluk.shared.ekranAday(url)
            }
        }
    }

    private func ekranAday(_ url: URL) {
        let es = EsYonetici.shared.birincil   // otomatik gonderim yalniz birincil ese
        guard Self.ekranGonder, AktarModel.shared.enabled, EsYonetici.shared.bagli(es) else { return }
        let ad = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path),
              EkranGoruntusu.adUygun(ad) || (Self.mdEkranGoruntusu(url) && EkranGoruntusu.uzantilar.contains(url.pathExtension.lowercased()))
        else { return }
        AktarModel.shared.send([url], oto: AktarTeklif.otoEkran, es: es)
    }

    private static func mdEkranGoruntusu(_ url: URL) -> Bool {
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let v = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) else { return false }
        return (v as? NSNumber)?.boolValue ?? false
    }

    // MARK: Medya (18.5)

    func medyaKomutu(_ k: MedyaKomut, es: Data) {
        guard Self.medyaIzin else { hata("kapali", "medya", es: es); return }
        switch MedyaEslem.eslem(k) {
        case .tus(let kod): Self.medyaTusu(kod)
        case .ses(let d):
            let src = "set volume output volume ((output volume of (get volume settings)) + \(d))"
            NSAppleScript(source: src)?.executeAndReturnError(nil)
            MedyaTuslari.shared.durumYolla()
        case .sessizDegistir:
            let src = "set volume output muted (not (output muted of (get volume settings)))"
            NSAppleScript(source: src)?.executeAndReturnError(nil)
            MedyaTuslari.shared.durumYolla()
        }
    }

    private static func medyaTusu(_ kod: Int) {
        MedyaTuslari.shared.kendiOlayi(kod)   // tus yakalayici bunu geri yonlendirmesin (18.7)
        for asagi in [true, false] {
            let durum = asagi ? 0xA : 0xB
            let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                        modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(durum << 8)),
                                        timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                        data1: (kod << 16) | (durum << 8), data2: -1)
            let cg = ev?.cgEvent
            cg?.setIntegerValueField(.eventSourceUserData, value: MedyaTuslari.isaret)
            cg?.post(tap: .cghidEventTap)
        }
    }
}

/// Hizmetler menusu "Telefonda aç" (Info.plist NSServices, NSMessage = telefondaAc).
final class GunlukServisleri: NSObject {
    @objc func telefondaAc(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let metin = pboard.string(forType: .string) ?? ""
        MainActor.assumeIsolated {
            if let u = LinkDogrula.ilkUrl(metinde: metin) { Gunluk.shared.linkGonder(u.absoluteString) }
            else { AktarModel.shared.externalNotice(String(localized: "Seçimde http/https bağlantısı yok")) }
        }
    }
}
