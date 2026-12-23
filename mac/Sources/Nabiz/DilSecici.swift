// Ayarlar > Genel > Dil: Sistem / Turkce / English. AppleLanguages tercihi uygulamaya ozeldir; degisiklik yeniden baslatinca gecerli olur.
import SwiftUI
import AppKit

struct DilSecici: View {
    private static let anahtar = "AppleLanguages"
    @State private var secim: String = DilSecici.okunan()
    @State private var degisti = false

    /// "" = sistem, "tr", "en".
    private static func okunan() -> String {
        guard let id = Bundle.main.bundleIdentifier,
              let l = (UserDefaults.standard.persistentDomain(forName: id)?[anahtar] as? [String])?.first else { return "" }
        return l.hasPrefix("tr") ? "tr" : (l.hasPrefix("en") ? "en" : "")
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            if degisti {
                Button(String(localized: "Yeniden başlat")) { Self.yenidenBaslat() }.controlSize(.small)
            }
            Picker(String(localized: "Dil"), selection: $secim) {
                Text("Sistem").tag("")
                Text("Türkçe").tag("tr")
                Text("English").tag("en")
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
            .onChange(of: secim) { _, yeni in
                if yeni.isEmpty { UserDefaults.standard.removeObject(forKey: Self.anahtar) }
                else { UserDefaults.standard.set([yeni], forKey: Self.anahtar) }
                degisti = true
            }
        }
    }

    private static func yenidenBaslat() {
        let yol = Bundle.main.bundleURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open -n \"$0\"", yol]
        try? p.run()
        NSApp.terminate(nil)
    }
}
