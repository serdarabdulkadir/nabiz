// Uzaktan erisim gostergesi (docs/protokol.md bolum 22.3): telefon kumanda ederken, ekran goruntusu alirken
// ya da Mac dosyalarina erisirken menu cubugu simgesinde rozet + ekranin ust ortasinda cam kapsul.
// "Kes" bu oturum icin o erisimleri kapatir. 2 dk olay gelmezse gosterge kalkar. Kural NabizCore UzakGostergePolitika'da.
import AppKit
import SwiftUI
import NabizCore

@MainActor @Observable
final class UzakGosterge {
    static let shared = UzakGosterge()

    /// Gorunen turler (en yenisi once). Bos ise gosterge yok.
    private(set) var gorunur: [UzakErisimTuru] = []
    var etkin: Bool { !gorunur.isEmpty }

    @ObservationIgnored private var defter = EsErisimDefteri()
    @ObservationIgnored private var saat: Task<Void, Never>?
    @ObservationIgnored private var panel: NSPanel?

    private static func simdi() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Kullanici bu esin oturumunda bu erisimi kesti mi.
    func kesildi(_ tur: UzakErisimTuru, es: Data) -> Bool { defter.kesildi(tur, es: es) }

    /// Telefon bir erisim kullandi (kabul edilen olay / istek).
    func olay(_ tur: UzakErisimTuru, es: Data) {
        guard defter.olay(tur, es: es, simdi: Self.simdi()) else { return }
        yenile()
        guard saat == nil else { return }
        saat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                self.yenile()
                if !self.etkin { self.saat = nil; return }
            }
        }
    }

    /// Kapsuldeki "Kes": gorunen erisimleri kullanan esler icin bu oturumda kapanir.
    func kes() {
        for c in defter.kes(gorunur) where c.tur == .kumanda { KumandaAlici.shared.kes(es: c.es) }
        yenile()
    }

    /// O esin oturumu bitti: kesmeleri ve gostergedeki payi sifirlanir.
    func oturumBitti(es: Data) {
        defter.oturumBitti(es: es)
        if defter.birlesik.isEmpty { saat?.cancel(); saat = nil }
        yenile()
    }

    private func yenile() {
        let yeni = UzakGostergePolitika.gorunur(defter.birlesik, simdi: Self.simdi())
        if yeni != gorunur { gorunur = yeni }
        if etkin { goster() } else { panel?.orderOut(nil) }
    }

    static func metin(_ t: UzakErisimTuru) -> String {
        switch t {
        case .kumanda: String(localized: "Telefon kumanda ediyor")
        case .ekran: String(localized: "Telefon ekranını görüntülüyor")
        case .dosya: String(localized: "Telefon dosyalarına erişiyor")
        }
    }

    // MARK: Kapsul penceresi

    private func goster() {
        let p = panel ?? yap()
        panel = p
        guard let host = p.contentView else { return }
        let boy = host.fittingSize
        let ekran = NSScreen.main ?? NSScreen.screens.first
        let alan = ekran?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        p.setFrame(NSRect(x: alan.midX - boy.width / 2, y: alan.maxY - boy.height - 8, width: boy.width, height: boy.height), display: true)
        if !p.isVisible { p.orderFrontRegardless() }
    }

    private func yap() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: UzakGostergeView(model: self))
        host.sizingOptions = [.intrinsicContentSize]
        p.contentView = host
        return p
    }
}

private struct UzakGostergeView: View {
    var model: UzakGosterge

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: model.gorunur.first == .kumanda ? "hand.point.up.left.fill" : "eye.fill")
                .foregroundStyle(Palette.warning)
            Text(model.gorunur.map(UzakGosterge.metin).joined(separator: " · "))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Text("·").foregroundStyle(Palette.textSecondary)
            Button("Kes") { model.kes() }
                .buttonStyle(CapsuleButtonStyle(minHeight: 24))
                .help("Bu oturum için kapat")
        }
        .padding(.leading, Space.md)
        .padding(.trailing, Space.xs)
        .padding(.vertical, Space.xs)
        .glassCapsule()
        .padding(Space.sm)
        .fixedSize()
    }
}
