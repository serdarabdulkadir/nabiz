// Yuzen arama baloncugu (ORBIO FloatingCallBubble'dan): arama surerken ekranin sag ustunde, surukle-birak kapsul.
// Cagri yonetimi izni yoksa dugmesiz yalniz bilgi gosterir. Bitince 2 sn "Arama bitti".
import AppKit
import SwiftUI
import Observation
import NabizCore

@MainActor @Observable
final class BubbleModel {
    var call = CallState(durum: .bosta)
    var startedAt: Date?
    var ended = false
    var visible = false
}

private struct CallBubbleView: View {
    let bubble: BubbleModel
    let phone: PhoneModel
    let open: () -> Void
    let dragChanged: () -> Void
    let dragEnded: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var call: CallState { bubble.call }
    private var contact: ContactRecord? { phone.contact(for: call.numara) }
    private var title: String { contact?.ad ?? call.kisiAdi ?? call.numara ?? String(localized: "Bilinmeyen numara") }
    private var ringing: Bool { call.durum == .caliyor && call.yon == .gelen && !bubble.ended }

    /// Ad varsa altinda numara; ad yoksa baslik zaten numaradir.
    private var numberLine: String? {
        guard let n = call.numara, n != title else { return nil }
        return n
    }

    var body: some View {
        VStack(spacing: Space.md) {
            HStack(spacing: Space.md) {
                ContactAvatar(record: contact, name: call.kisiAdi ?? call.numara, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    if let numberLine {
                        Text(numberLine).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                            .monospacedDigit().lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                status.font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
                    .monospacedDigit().lineLimit(1).fixedSize()
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { _ in dragChanged() }
                .onEnded { _ in dragEnded() })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if CallBubbleView.hasButtons(bubble: bubble, phone: phone) { buttons }
        }
        .padding(Space.md)
        .frame(width: CallBubbleController.width, height: CallBubbleView.height(bubble: bubble, phone: phone))
        .glassTile(cornerRadius: Radius.tile)
        .scaleEffect(reduceMotion ? 1 : (bubble.visible ? 1 : 0.9))
        .opacity(bubble.visible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : Motion.spring, value: bubble.visible)
    }

    static func hasButtons(bubble: BubbleModel, phone: PhoneModel) -> Bool {
        !bubble.ended && phone.perm.cagriYonetimi && bubble.call.durum != .bosta
    }

    /// Bilgi satiri 64; dugme satiri varsa + 32 dugme + 12 aralik.
    static func height(bubble: BubbleModel, phone: PhoneModel) -> CGFloat {
        hasButtons(bubble: bubble, phone: phone) ? 108 : 64
    }

    @ViewBuilder
    private var status: some View {
        if bubble.ended {
            Text("Arama bitti")
        } else {
            switch call.durum {
            case .araniyor: Text("Arıyor…")
            case .caliyor: Text("Çalıyor")
            case .acik:
                if let start = bubble.startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let t = max(0, Int(ctx.date.timeIntervalSince(start)))
                        Text(String(format: "%02d:%02d", t / 60, t % 60))
                    }
                } else {
                    Text("Sürüyor")
                }
            case .bosta: Text("")
            }
        }
    }

    /// Calarken esit boy Reddet / Yanitla; acikken (ya da giden aramada) tek genis Kapat.
    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: Space.sm) {
            if ringing {
                action("phone.down.fill", String(localized: "Reddet"), Palette.critical) { phone.reject() }
                action("phone.fill", String(localized: "Yanıtla"), Palette.charging) { phone.answer() }
            } else {
                action("phone.down.fill", String(localized: "Kapat"), Palette.critical) { phone.hangup() }
            }
        }
    }

    private func action(_ symbol: String, _ label: String, _ color: Color, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(label, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Capsule(style: .continuous).fill(color))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .help(label)
    }
}

@MainActor
final class CallBubbleController {
    static let shared = CallBubbleController()

    private static let positionKey = "aramaBaloncuguKonum"
    static let width: CGFloat = 320
    /// Baloncugun o anki boyu (dugme satiri varsa daha uzun).
    private var size: NSSize { NSSize(width: Self.width, height: CallBubbleView.height(bubble: model, phone: PhoneModel.shared)) }
    private static let margin: CGFloat = 16

    private let model = BubbleModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var dragStartOrigin: NSPoint?
    private var dragStartMouse: NSPoint?

    /// Gorunurken pencerenin ekran cercevesi (Aktar baloncugu altina dizilir).
    var visibleFrame: NSRect? { (panel?.isVisible ?? false) && model.visible ? panel?.frame : nil }

    /// Arama / izin / baglanti degisince cagrilir: aramayi gosterir, bittiyse 2 sn sonra kapatir.
    func update() {
        let phone = PhoneModel.shared
        let enabled = UserDefaults.standard.object(forKey: SettingsKey.phoneCallBubble) as? Bool ?? true
        let active = phone.isConnected && phone.callState.durum != .bosta
        if active && enabled {
            hideTask?.cancel(); hideTask = nil
            model.call = phone.callState
            model.startedAt = phone.callStartedAt
            model.ended = false
            if !(panel?.isVisible ?? false) || !model.visible { show() } else { fitSize() }
        } else if panel?.isVisible ?? false, model.visible {
            if phone.isConnected && enabled {
                guard hideTask == nil else { return }
                model.ended = true
                fitSize()
                scheduleHide(after: 2)
            } else {
                hideTask?.cancel()
                scheduleHide(after: 0)   // baglanti koptu / ayar kapali: "bitti" gostermeden kapat
            }
        }
    }

    private func scheduleHide(after seconds: Double) {
        hideTask = Task { [weak self] in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled, let self else { return }
            self.model.visible = false
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
            self.hideTask = nil
        }
    }

    /// Dugme satiri gelip gidince ust kenar sabit kalir, boy degisir.
    private func fitSize() {
        guard let panel, abs(panel.frame.height - size.height) > 0.5 else { return }
        var f = panel.frame
        let top = f.maxY
        f.size = size
        f.origin.y = top - size.height
        panel.setFrame(f, display: true)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        panel.invalidateShadow()
    }

    private func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setContentSize(size)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        panel.setFrameOrigin(initialOrigin())
        panel.orderFrontRegardless()
        Task { @MainActor [model] in model.visible = true }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = CallBubbleView(bubble: model, phone: PhoneModel.shared,
                                  open: { PhoneWindow.show(.aramalar) },
                                  dragChanged: { [weak self] in self?.dragChanged() },
                                  dragEnded: { [weak self] in self?.dragEnded() })
            .preferredColorScheme(.dark)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        return p
    }

    // MARK: Konum

    private func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func initialOrigin() -> NSPoint {
        if let saved = UserDefaults.standard.dictionary(forKey: Self.positionKey) as? [String: Double],
           let x = saved["x"], let y = saved["y"] {
            return clamp(NSPoint(x: x, y: y), snap: false)
        }
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? visible
        let y = min(frame.maxY - 44 - size.height, visible.maxY - size.height - 4)
        return NSPoint(x: visible.maxX - size.width - Self.margin, y: y)
    }

    /// Ekran sinirinda sikistirir; `snap` ise kenara 24 pt yakinsa kenar bosluguna yaslar.
    private func clamp(_ origin: NSPoint, snap: Bool) -> NSPoint {
        let center = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let visible = screen(containing: center)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let minX = visible.minX, maxX = visible.maxX - size.width
        let minY = visible.minY, maxY = visible.maxY - size.height
        var x = min(max(origin.x, minX), maxX), y = min(max(origin.y, minY), maxY)
        if snap {
            let m = Self.margin
            if x - minX < 24 { x = minX + m } else if maxX - x < 24 { x = maxX - m }
            if y - minY < 24 { y = minY + m } else if maxY - y < 24 { y = maxY - 4 }
        }
        return NSPoint(x: x, y: y)
    }

    private func dragChanged() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragStartOrigin == nil { dragStartOrigin = panel.frame.origin; dragStartMouse = mouse }
        guard let o = dragStartOrigin, let m = dragStartMouse else { return }
        panel.setFrameOrigin(NSPoint(x: o.x + mouse.x - m.x, y: o.y + mouse.y - m.y))
    }

    private func dragEnded() {
        defer { dragStartOrigin = nil; dragStartMouse = nil }
        guard let panel else { return }
        let target = clamp(panel.frame.origin, snap: true)
        panel.animator().setFrameOrigin(target)
        UserDefaults.standard.set(["x": Double(target.x), "y": Double(target.y)], forKey: Self.positionKey)
    }
}
