// QR eslesme (docs/protokol.md bolum 24): jeton yonetimi (yalniz bellek), host listesi, QR goruntusu,
// eslesme penceresi (hos geldin / yeni telefon). Protokol mantigi NabizCore EslesQR + PeerSession'da.
import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import NabizCore

@MainActor @Observable
final class EslesModel {
    static let shared = EslesModel()
    static let indirmeURL = "https://github.com/serdarabdulkadir/nabiz/releases/latest"
    /// Jeton 600 sn gecerli; ekrandaki QR suresi dolmadan yenilenir.
    private static let yenilemeSn: TimeInterval = 540
    private static let hostKontrolSn: UInt64 = 20

    enum Durum: Equatable {
        case kapali
        case hazirlaniyor
        case bekliyor
        case agYok          // Mac'in IPv4 adresi yok: QR uretilemez
        case baglaniyor     // telefon kanit yolladi
        case bagli(String)  // telefon adi
    }

    private(set) var durum: Durum = .kapali
    private(set) var qr: NSImage?
    private(set) var davetURL: String?
    /// Son reddedilen deneme (kisa uyari; yeni QR'da silinir).
    private(set) var uyari: String?
    let indirQR: NSImage? = EslesModel.qrResmi(EslesModel.indirmeURL)

    @ObservationIgnored private var depo = EslesJetonDeposu()
    @ObservationIgnored private var dongu: Task<Void, Never>?
    @ObservationIgnored private var kullananlar = Set<String>()

    /// Suresi icinde jeton var: QR ekrani acik (PhoneModel yeni baglantiyi `qrKabul` ile acar).
    var acik: Bool { depo.acik() }

    func ac(_ kim: String) {
        kullananlar.insert(kim)
        guard dongu == nil else { return }
        uyari = nil
        durum = .hazirlaniyor
        dongu = Task { [weak self] in await self?.calis() }
    }

    func kapat(_ kim: String) {
        kullananlar.remove(kim)
        guard kullananlar.isEmpty else { return }
        durdur()
        durum = .kapali
    }

    /// Yeni QR (ornek: basarili eslesmeden sonra baska telefon baglamak).
    func yenidenBaslat() {
        durdur()
        guard !kullananlar.isEmpty else { durum = .kapali; return }
        uyari = nil
        durum = .hazirlaniyor
        dongu = Task { [weak self] in await self?.calis() }
    }

    func kanitDogrula(_ kanit: Data, telefonPub: Data, macPub: Data) -> Bool {
        if durum == .bekliyor { durum = .baglaniyor }
        return depo.tuket(kanit: kanit, telefonPub: telefonPub, macPub: macPub)
    }

    /// Yeni telefon pinlendi (QR ya da SAS yedek yolu).
    func tamamlandi(ad: String) {
        guard !kullananlar.isEmpty else { return }
        durdur()
        durum = .bagli(ad)
        NSSound(named: "Glass")?.play()
    }

    func reddedildi() {
        guard dongu != nil else { return }
        if durum == .baglaniyor { durum = .bekliyor }
        uyari = String(localized: "Bir telefon geçersiz ya da süresi dolmuş QR ile denedi. Bu QR'ı yeniden okutun.")
    }

    private func durdur() {
        dongu?.cancel(); dongu = nil
        depo.hepsiniSil()
        qr = nil; davetURL = nil
    }

    private func calis() async {
        var jeton: Data?
        var jetonAni = Date.distantPast
        var sonHostlar: [String] = []
        while !Task.isCancelled {
            let bilgi = PhoneModel.shared.eslesBilgisi
            let hostlar = await NetworkAddresses.qrHosts(port: bilgi.port)
            guard !Task.isCancelled else { return }
            if hostlar.isEmpty {
                durum = .agYok; qr = nil; davetURL = nil; sonHostlar = []
            } else {
                let yenile = jeton == nil || Date().timeIntervalSince(jetonAni) >= Self.yenilemeSn
                if yenile { jeton = depo.yeni(); jetonAni = Date() }
                if yenile || hostlar != sonHostlar, let jeton {
                    let davet = EslesQRDavet(id: bilgi.id, ad: bilgi.ad, pk: bilgi.pk, jeton: jeton, hostlar: hostlar)
                    davetURL = davet.url
                    qr = Self.qrResmi(davet.url)
                    sonHostlar = hostlar
                }
                if durum == .hazirlaniyor || durum == .agYok { durum = .bekliyor }
            }
            try? await Task.sleep(for: .seconds(Self.hostKontrolSn))
        }
    }

    /// CoreImage QR (duzeltme M), keskin buyutulmus; koyu kare beyaz zemin (okunabilirlik).
    static func qrResmi(_ metin: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(metin.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.extent.width, height: out.extent.height))
    }
}

/// Eslesme penceresi: `hosgeldin` (ilk acilis, 3 adim) ya da `yeniTelefon` (Ayarlar > Telefon, yalniz QR).
@MainActor
enum EslesPenceresi {
    enum Mod { case hosgeldin, yeniTelefon }

    private static var window: NSWindow?
    private static let kapanis = KapanisDelegesi()
    static let minSize = NSSize(width: 460, height: 560)

    /// Ilk acilista ya da pinli telefon yokken (bir kez; "Daha sonra" ile atlanir).
    static func gerekirseGoster() {
        guard PhoneModel.shared.paired == nil, !UserDefaults.standard.bool(forKey: SettingsKey.hosgeldinGoruldu) else { return }
        show(.hosgeldin)
    }

    static func show(_ mod: Mod) {
        if let w = window {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        EslesModel.shared.ac("pencere")
        let view = EslesPencereView(mod: mod) { close() }.preferredColorScheme(.dark)
        let host = NSHostingController(rootView: view)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = mod == .hosgeldin ? String(localized: "Nabız'a hoş geldin") : String(localized: "Yeni telefon bağla")
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.contentMinSize = minSize
        w.setContentSize(NSSize(width: 520, height: 640))
        // Ekran sinirina gore: kucuk ekranda gorunur alana sigdir.
        if let vis = NSScreen.main?.visibleFrame, vis.height < 700 {
            w.setContentSize(NSSize(width: 520, height: max(minSize.height, vis.height - 40)))
        }
        w.center()
        w.delegate = kapanis
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }

    fileprivate static func kapandi() {
        window = nil
        UserDefaults.standard.set(true, forKey: SettingsKey.hosgeldinGoruldu)
        EslesModel.shared.kapat("pencere")
    }

    private final class KapanisDelegesi: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { EslesPenceresi.kapandi() }
        }
    }
}
