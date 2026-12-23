// Eslesme istegi: telefon ilk kez baglaninca ekranin ortasinda kendiliginden acilan kucuk pencere.
// Kullanici menu cubugu panelini acmadan kodu karsilastirip onaylar.
import SwiftUI
import AppKit

@MainActor
enum SASPrompt {
    private static var panel: NSPanel?

    static func show(code: String, baglanti: Int) {
        hide()
        let view = SASPromptView(code: code, phoneName: PhoneModel.shared.phoneName) { accepted in
            EsYonetici.shared.confirmSAS(accepted: accepted, baglanti: baglanti)
            hide()
        }
        .preferredColorScheme(.dark)
        let host = NSHostingController(rootView: view)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 250),
                        styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.contentViewController = host
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.center()
        p.orderFrontRegardless()
        p.makeKey()
        NSSound(named: "Glass")?.play()
        panel = p
    }

    static func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct SASPromptView: View {
    let code: String
    let phoneName: String?
    let decide: (Bool) -> Void

    var body: some View {
        VStack(spacing: Space.md) {
            Image(systemName: "smartphone")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Palette.accent)
                .frame(width: 52, height: 52)
                .background(Palette.accentSoft, in: Circle())
                .accessibilityHidden(true)
            Text("Telefon eşleşmek istiyor")
                .font(NabizFont.headline).foregroundStyle(Palette.text)
            Text(code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code)
                .font(NabizFont.code).kerning(6).foregroundStyle(Palette.text)
                .accessibilityLabel("Kod \(code.map(String.init).joined(separator: " "))")
            Text("Telefonda aynı kod görünüyorsa onayla.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.textSecondary)
            HStack(spacing: Space.sm) {
                Button { decide(false) } label: { Text("Reddet").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(CapsuleButtonStyle(minHeight: 36, expand: true))
                Button { decide(true) } label: { Text("Onayla").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 36, expand: true))
            }
            .padding(.top, Space.xs)
        }
        .padding(.horizontal, Space.xxl)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.xl)
        .tint(Palette.accent)
        .frame(width: 340)
    }
}
