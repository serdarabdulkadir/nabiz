// Ayarlar penceresi: kendi NSWindow'u; icerik NavigationSplitView (kenar cubugu + grouped Form).
// Yeniden boyutlanabilir; en kucuk boyut SettingsView'deki minWidth / minHeight ile ayni. Boyut ve konum hatirlanir.
import SwiftUI
import AppKit

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?
    static let minSize = NSSize(width: 680, height: 460)

    static func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView())
            // Kenar cubugu dugmesi ve baslik SwiftUI'den pencere arac cubuguna gecer.
            host.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.contentViewController = host
            w.title = String(localized: "Nabız Ayarları")
            w.isReleasedWhenClosed = false
            w.toolbarStyle = .unified
            w.titlebarSeparatorStyle = .automatic
            w.contentMinSize = minSize
            w.setContentSize(NSSize(width: 780, height: 600))
            w.center()
            w.setFrameAutosaveName("NabizAyarlar")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
