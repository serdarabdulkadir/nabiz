// Menu cubugu uygulamasi: Dock simgesi yok, MenuBarExtra(.window); ayarlar kendi penceresinde (SettingsWindow).
import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let servisler = GunlukServisleri()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AlertCenter.shared.start(); MonitorModel.shared.start(); PhoneModel.shared.start(); AIStore.shared.start(); AktarModel.shared.start(); BrowserModel.shared.start(); LocalSendModel.shared.start(); Gunluk.shared.start()
            NSApp.servicesProvider = servisler
            if CommandLine.arguments.contains("--ayarlar") { SettingsWindow.show() }
            // Test kancasi (yalniz ortam degiskeniyle): uzak masaustu penceresini ac, kod verildiyse baglan. Kod loglanmaz.
            #if NABIZ_UZAK_MASAUSTU   // Uzak masaustu 1.0'a girmiyor
            let ortam = ProcessInfo.processInfo.environment
            if ortam["NABIZ_UZAK_AC"] == "1" {
                UzakMasaustuPencere.shared.goster()
                if let kod = ortam["NABIZ_UZAK_KOD"], !kod.isEmpty { _ = UzakMasaustuModel.shared.baglan(kod) }
            }
            #endif
            // Ilk acilis kurulumu (docs/protokol.md bolum 24.3): pinli telefon yoksa bir kez.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                EslesPenceresi.gerekirseGoster()
            }
        }
    }
}

@main
struct NabizApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = MonitorModel.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
                .preferredColorScheme(.dark)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}
