// Panel dis kosesi: sistem MenuBarExtra penceresinin kucuk yaricapi yerine eşmerkezli kendi sekli
// (dis = karo 22 + panel padding 12 = 34). Pencerede gorunen tek sekil bu: sistem arka planlari gizlenir.
// Pencere yuksekligi SwiftUI'nin olctugu yukseklige her turda esitlenir (PanelHeightDriver kare kare surer).
import SwiftUI
import AppKit
import QuartzCore
import NabizCore

enum PanelShape {
    static let radius = Radius.panel
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

extension View {
    @ViewBuilder
    func panelChrome() -> some View {
        // Panel tek cam katmandir; icindeki karolar duz yuzey cizer (GlassSurface, camIcinde).
        let base = self
            .environment(\.camIcinde, true)
            .background(PanelWindowAccessor())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in PanelWindow.fit(height: h) }
        if #available(macOS 26, *) {
            base
                .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: PanelShape.radius, style: .continuous)) }
                .clipShape(PanelShape.shape)
        } else {
            base
                .background(.regularMaterial, in: PanelShape.shape)
                .background(Glass.tint, in: PanelShape.shape)
                .overlay(PanelShape.shape.strokeBorder(Glass.rim, lineWidth: 1))
                .clipShape(PanelShape.shape)
        }
    }
}

/// Panel penceresine erisim: MenuBarExtra pencereyi kendiliginden kucultmuyor, icerik boyuna biz getiririz.
@MainActor
enum PanelWindow {
    static weak var window: NSWindow?
    static var top: CGFloat?

    static func fit(height: CGFloat) {
        guard let window, height > 50 else { return }
        let target = window.frameRect(forContentRect: NSRect(origin: .zero, size: CGSize(width: window.frame.width, height: height))).height
        guard abs(window.frame.height - target) > 0.5 else { return }
        var f = window.frame
        let t = top ?? f.maxY
        f.size.height = target
        f.origin.y = t - target
        window.setFrame(f, display: true)
        DispatchQueue.main.async { window.invalidateShadow() }
    }
}

/// Panel icerik alaninin yuksekligi tek yaydan (Motion 0.35 / 0.82) kare kare uretilir. SwiftUI bu degerle
/// cizer, `panelChrome` olculen yuksekligi ayni turda pencereye yazar: pencere, cam sekil ve icerik ayni
/// degerde kalir (iki asamali zipama yok). Hedef degisirse o anki deger ve hizdan devam eder.
@MainActor
@Observable
final class PanelHeightDriver {
    private(set) var height: CGFloat?
    @ObservationIgnored private var animation: PanelHeightAnimation?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private lazy var ticker = DisplayTicker { [weak self] in self?.tick() }
    @ObservationIgnored private let spring = PanelSpring(response: Motion.springResponse, damping: Motion.springDamping)

    /// animated = false (ilk olcum ya da az hareket): aninda.
    func move(to target: CGFloat, animated: Bool) {
        guard animated, let current = height else {
            stop()
            height = target
            return
        }
        let now = CACurrentMediaTime()
        if let a = animation {
            guard abs(a.target - Double(target)) > 0.01 else { return }
            animation = a.retargeted(to: Double(target), at: now)
        } else {
            guard abs(current - target) > 0.5 else { height = target; return }
            animation = PanelHeightAnimation(spring: spring, from: Double(current), to: Double(target), at: now)
        }
        start()
    }

    private func tick() {
        guard let a = animation else { stop(); return }
        let now = CACurrentMediaTime()
        if a.isFinished(at: now) {
            height = CGFloat(a.target)
            stop()
        } else {
            height = max(0, CGFloat(a.value(at: now)))
        }
    }

    private func start() {
        guard link == nil, timer == nil else { return }
        // Ekran yenilemesine bagli adim; pencere yoksa 120 Hz zamanlayici.
        if let view = PanelWindow.window?.contentView {
            let l = view.displayLink(target: ticker, selector: #selector(DisplayTicker.step(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func stop() {
        animation = nil
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
    }
}

@MainActor
private final class DisplayTicker: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func step(_ link: CADisplayLink) { action() }
}

/// MenuBarExtra penceresini saydam yapar, sistemin arka plan efekt gorunumlerini gizler.
private struct PanelWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { AccessorView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class AccessorView: NSView {
        private var topY: CGFloat?
        private var adjusting = false
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            PanelWindow.window = window
            apply(window)
            observe(window)
            // Sistem gorunumleri pencere gosterilirken yeniden kurulabilir: bir kez daha uygula.
            DispatchQueue.main.async { [weak window, weak self] in
                guard let window else { return }
                self?.apply(window)
                self?.topY = Self.anchoredTop(window)
                PanelWindow.top = self?.topY
            }
        }

        /// Yukseklik degisince ust kenar sabit kalir (pencere kaymaz).
        private func observe(_ window: NSWindow) {
            guard observers.isEmpty else { return }
            let nc = NotificationCenter.default
            // Ust kenar, panel gosterildiginde sistemin koydugu yerdir (menu cubugunun hemen alti).
            observers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.apply(window)
                    self.topY = Self.anchoredTop(window)
                    PanelWindow.top = self.topY
                }
            })
            // Panel her gosterildiginde sistem arka planini yeniden kurabilir.
            observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window, window.occlusionState.contains(.visible) else { return }
                    self.apply(window)
                }
            })
            observers.append(nc.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window, !self.adjusting else { return }
                    let top = self.topY ?? Self.anchoredTop(window)
                    if abs(window.frame.maxY - top) > 0.5 {
                        self.adjusting = true
                        var f = window.frame
                        f.origin.y = top - f.height
                        window.setFrame(f, display: true)
                        self.adjusting = false
                    }
                    // Yeni boyutta katman kirpmasi korunsun ve golge yeniden hesaplansin.
                    self.apply(window)
                }
            })
        }

        /// Pencerenin ust kenari: mevcut konum, ama menu cubugundan 40 pt'den fazla asagi kaymissa menu cubugunun hemen alti.
        static func anchoredTop(_ window: NSWindow) -> CGFloat {
            guard let screen = window.screen ?? NSScreen.main else { return window.frame.maxY }
            let barBottom = screen.visibleFrame.maxY
            let top = window.frame.maxY
            return (top < barBottom - 40 || top > screen.frame.maxY) ? barBottom - 6 : top
        }

        private var logged = false

        /// Gorunen tek sekil bizim panelimiz olsun: pencere saydam, sistemin arka plan gorunumleri (macOS 15
        /// NSVisualEffectView, macOS 26 NSGlassEffectView ya da ozel arka plan siniflari) gizli, icerigin
        /// atalari panel yaricapiyla kirpili. Sistem bunlari pencere her gosterildiginde yeniden kurabildigi
        /// icin anahtar olma / gorunurluk / boyut degisiminde yeniden uygulanir.
        func apply(_ window: NSWindow) {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            guard let content = window.contentView else { return }
            var chain: [NSView] = [content]
            var cur = content.superview
            while let v = cur { chain.append(v); cur = v.superview }
            var hidden: [String] = []
            for ancestor in chain.dropFirst() {
                for sub in ancestor.subviews where !chain.contains(where: { $0 === sub }) {
                    hideBackdrops(in: sub, hidden: &hidden)
                }
            }
            for v in chain {
                // Atalardan biri sistem cami ise gizlenemez (icerigi tasir): yaricapini panele esitle.
                if #available(macOS 26, *), let glass = v as? NSGlassEffectView {
                    glass.cornerRadius = PanelShape.radius
                }
                v.wantsLayer = true
                v.layer?.backgroundColor = .clear
                v.layer?.cornerRadius = PanelShape.radius
                v.layer?.cornerCurve = .continuous
                v.layer?.masksToBounds = true
                v.layer?.borderWidth = 0
            }
            window.invalidateShadow()
            if !logged {
                logged = true
                NSLog("Nabiz panel: pencere %@, katmanlar %@, gizlenen %@", String(describing: type(of: window)),
                      chain.map { String(describing: type(of: $0)) }.joined(separator: " > "),
                      hidden.isEmpty ? "-" : hidden.joined(separator: ", "))
            }
        }

        /// Icerik zincirinde olmayan sistem arka planlarini (ve icindekileri) gizler.
        private func hideBackdrops(in view: NSView, hidden: inout [String]) {
            if Self.isBackdrop(view) {
                if !view.isHidden || view.alphaValue != 0 { hidden.append(String(describing: type(of: view))) }
                view.isHidden = true
                view.alphaValue = 0
                return
            }
            for sub in view.subviews { hideBackdrops(in: sub, hidden: &hidden) }
        }

        private static func isBackdrop(_ view: NSView) -> Bool {
            if view is NSVisualEffectView { return true }
            if #available(macOS 26, *), view is NSGlassEffectView { return true }
            let name = String(describing: type(of: view))
            return ["VisualEffect", "Glass", "Backdrop", "Background"].contains { name.contains($0) }
        }
    }
}
