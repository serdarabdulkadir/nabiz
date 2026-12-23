// Aktar baloncugu: onay bekleyen gelen aktarim / izin istekleri icin ekranin sag ustunde yuzen kartlar (CallBubble kalibi).
// Kaynaklar: AktarModel.records (telefon, LocalSend, Quick Share) ve BrowserModel (tarayici izni + dosya teklifi).
// Kabul edilince ilerleme (halka + yuzde + hiz), bitince "Bitti" 4 sn. Esc yalniz gizler; kayit panelde bekler.
import AppKit
import SwiftUI
import Observation
import NabizCore

extension SettingsKey {
    static let aktarBubble = "aktar.bubble"   // gelen istekleri baloncukta goster, varsayilan ACIK
}

struct AktarBubbleItem: Identifiable, Equatable {
    enum Kind: Equatable { case aktar, tarayiciIzin, tarayiciTeklif }
    enum Phase: Equatable { case bekliyor, suruyor(oran: Double, hiz: Double), bitti }
    let id: String          // "a:<aid>", "c:<cid>", "o:<aid>"
    let kind: Kind
    var key: String         // aid / cid
    var name: String
    var glyph: String
    var detail: String
    var pin: String?
    var phase: Phase
}

@MainActor @Observable
final class AktarBubbleModel {
    var items: [AktarBubbleItem] = []
    var visible = false
    /// Ust uste en cok 3 kart; kalani "+N".
    static let maxCards = 3
    var shown: [AktarBubbleItem] { Array(items.prefix(Self.maxCards)) }
    var extra: Int { max(0, items.count - Self.maxCards) }
}

private func byteText(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: max(0, n), countStyle: .file) }

private struct AktarBubbleCard: View {
    let item: AktarBubbleItem
    let first: Bool
    let accept: () -> Void
    let reject: () -> Void
    let hide: () -> Void
    let reveal: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: 10) {
                Image(systemName: item.glyph)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 36, height: 36)
                    .background(Palette.accentSoft, in: Circle())
                    .padding(4)
                    .overlay { if let h = halka { AktarHalka(fraction: h.oran, bekliyor: h.bekliyor, lineWidth: 3) } }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(item.detail).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    if let pin = item.pin {
                        Text("PIN \(pin)").font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Palette.text)
                    }
                }
                Spacer(minLength: 0)
            }
            switch item.phase {
            case .bekliyor: pendingButtons
            case .suruyor(let oran, let hiz): progress(oran, hiz)
            case .bitti: done
            }
        }
        .padding(Space.md)
        .frame(width: 320)
        .glassTile(cornerRadius: Radius.group)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var label: String {
        var s = "\(item.name), \(item.detail)"
        if let pin = item.pin { s += ", PIN \(pin)" }
        return s
    }

    private var pendingButtons: some View {
        HStack(spacing: Space.sm) {
            Button("Reddet", action: reject)
                .buttonStyle(CapsuleButtonStyle(expand: true))
                .accessibilityLabel("Reddet, \(item.name)")
            if first {
                Button(item.kind == .tarayiciIzin ? String(localized: "İzin ver") : String(localized: "Kabul et"), action: accept)
                    .buttonStyle(CapsuleButtonStyle(prominent: true, expand: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Kabul et, \(item.name)")
                Button("", action: hide).keyboardShortcut(.cancelAction).frame(width: 0, height: 0).opacity(0)
                    .accessibilityHidden(true)
            } else {
                Button(item.kind == .tarayiciIzin ? String(localized: "İzin ver") : String(localized: "Kabul et"), action: accept)
                    .buttonStyle(CapsuleButtonStyle(prominent: true, expand: true))
                    .accessibilityLabel("Kabul et, \(item.name)")
            }
        }
    }

    /// Simge cevresi halka: beklerken / baglanirken donen yay, surerken ilerleme, bitince yok (bolum 22.0).
    private var halka: (oran: Double?, bekliyor: Bool)? {
        switch item.phase {
        case .bekliyor: (nil, true)
        case .suruyor(let oran, _): oran <= 0 ? (nil, true) : (oran, false)
        case .bitti: nil
        }
    }

    private func progress(_ oran: Double, _ hiz: Double) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(Palette.track, lineWidth: 4)
                Circle().trim(from: 0, to: max(0.02, oran))
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : Motion.ring, value: oran)
            }
            .frame(width: 28, height: 28)
            Text(Dil.yuzde(Int(oran * 100))).font(NabizFont.ringValue)
            if hiz > 0 {
                Text("\(String(format: "%.1f", hiz / 1_048_576)) MB/sn").font(NabizFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Aktarılıyor, yüzde \(Int(oran * 100))")
    }

    private var done: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success).accessibilityHidden(true)
            Text("Bitti").font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
            Button("Finder'da göster", action: reveal).buttonStyle(CapsuleButtonStyle(minHeight: 28))
        }
    }
}

private struct AktarBubbleRoot: View {
    let model: AktarBubbleModel
    let ctl: AktarBubbleController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: Space.sm) {
            ForEach(Array(model.shown.enumerated()), id: \.element.id) { i, item in
                AktarBubbleCard(item: item, first: i == 0,
                                accept: { ctl.accept(item) }, reject: { ctl.reject(item) },
                                hide: { ctl.hideAll() }, reveal: { ctl.reveal(item) })
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
            }
            if model.extra > 0 {
                Text("+\(model.extra)").font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, Space.md).frame(height: 28)
                    .glassCapsule()
                    .accessibilityLabel("\(model.extra) istek daha")
            }
        }
        .frame(width: 340, alignment: .topTrailing)
        .frame(maxHeight: .infinity, alignment: .top)
        .opacity(model.visible ? 1 : 0)
        .animation(reduceMotion ? Motion.reduced : Motion.spring, value: model.items)
        .animation(reduceMotion ? Motion.reduced : Motion.spring, value: model.visible)
    }
}

/// Odak calmaz ama tiklanabilir; tuslar yalniz pencere anahtar olunca (tiklandiktan sonra) gelir.
private final class BubblePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AktarBubbleController {
    static let shared = AktarBubbleController()

    private static let width: CGFloat = 340
    private static let cardHeight: CGFloat = 112   // bekleyen kart; ilerleme / bitti daha kisa ama ayni yer ayrilir
    private static let chipHeight: CGFloat = 28
    private static let margin: CGFloat = 16

    private let model = AktarBubbleModel()
    private var panel: NSPanel?
    private var started = false
    private var tracked = Set<String>()          // bekleyen olarak gosterilmis, sonuca kadar izlenen kimlikler
    private var hidden = Set<String>()           // Esc ile gizlenen
    private var doneAt: [String: Date] = [:]
    private var closeTask: Task<Void, Never>?
    private var followTask: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true
        track()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AktarBubbleController.shared.refresh() }
        }
        refresh()
    }

    static var enabled: Bool { UserDefaults.standard.object(forKey: SettingsKey.aktarBubble) as? Bool ?? true }

    /// Gozlemlenen modeller degisince yeniden hesaplar (iz surme her seferinde yeniden kurulur).
    private func track() {
        withObservationTracking {
            _ = AktarModel.shared.records
            _ = BrowserModel.shared.clients
            _ = BrowserModel.shared.activity
        } onChange: {
            Task { @MainActor in
                AktarBubbleController.shared.refresh()
                AktarBubbleController.shared.track()
            }
        }
    }

    // MARK: Hesap

    private func refresh() {
        guard Self.enabled else {
            tracked.removeAll(); doneAt.removeAll()
            apply([])
            return
        }
        var out: [AktarBubbleItem] = []
        var live = Set<String>()

        for r in AktarModel.shared.records where r.yon == .gelen && !r.yedek {
            let id = "a:" + r.id
            if r.durum == .onayBekliyor || Self.basladi(r.durum) { tracked.insert(id) }   // sormadan kabul edilenler ilerlemeyle gorunur
            guard tracked.contains(id) else { continue }
            if hidden.contains(id) { live.insert(id); continue }
            let size = byteText(r.toplam)
            let name = r.cihaz.replacingOccurrences(of: #" \(PIN \d+\)$"#, with: "", options: .regularExpression)
            let detail = (r.dosyalar.count == 1 ? r.dosyalar[0].ad : AktarModel.describe(r.dosyalar)) + " · " + size
            let glyph = r.quickShare ? "dot.radiowaves.left.and.right" : (r.localSend ? "wifi" : "iphone")
            if let phase = phase(id, r.durum, oran: r.oran, hiz: r.hiz) {
                out.append(AktarBubbleItem(id: id, kind: .aktar, key: r.id, name: name, glyph: glyph, detail: detail, pin: r.pin, phase: phase))
                live.insert(id)
            }
        }
        for c in BrowserModel.shared.clients where c.state == .pending {
            let id = "c:" + c.id
            if hidden.contains(id) { live.insert(id); continue }
            out.append(AktarBubbleItem(id: id, kind: .tarayiciIzin, key: c.id, name: c.name, glyph: c.glyph,
                                       detail: String(localized: "Bu cihaza izin verilsin mi?"), pin: nil, phase: .bekliyor))
            live.insert(id)
        }
        for a in BrowserModel.shared.activity where a.yon == .gelen {
            let id = "o:" + a.id
            if a.durum == .onayBekliyor || Self.basladi(a.durum) { tracked.insert(id) }
            guard tracked.contains(id) else { continue }
            if hidden.contains(id) { live.insert(id); continue }
            if let phase = phase(id, a.durum, oran: a.oran, hiz: a.hiz) {
                out.append(AktarBubbleItem(id: id, kind: .tarayiciTeklif, key: a.id, name: a.cihaz, glyph: "safari",
                                           detail: a.baslik + " · " + byteText(a.toplam), pin: nil, phase: phase))
                live.insert(id)
            }
        }
        // Artik kayitta olmayan (reddedildi / hata) izleri temizle.
        tracked = tracked.filter { live.contains($0) }
        hidden = hidden.filter { live.contains($0) }
        doneAt = doneAt.filter { live.contains($0.key) }
        apply(out)
    }

    /// Gelen aktarim basladi (kabul edildi, veri akiyor ya da akmak uzere).
    private static func basladi(_ d: AktarDurum) -> Bool { d == .baglaniyor || d == .suruyor }

    /// nil: kart gosterilmez (hata, kesildi, suresi dolmus "bitti").
    private func phase(_ id: String, _ d: AktarDurum, oran: Double, hiz: Double) -> AktarBubbleItem.Phase? {
        switch d {
        case .onayBekliyor: return .bekliyor
        case .baglaniyor, .suruyor, .kesildi: return .suruyor(oran: oran, hiz: hiz)
        case .bitti:
            if doneAt[id] == nil {
                doneAt[id] = Date()
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self else { return }
                    self.tracked.remove(id)
                    self.refresh()
                }
            }
            return .bitti
        default: return nil
        }
    }

    // MARK: Pencere

    private func apply(_ items: [AktarBubbleItem]) {
        if items != model.items { model.items = items }
        if items.isEmpty {
            followTask?.cancel(); followTask = nil
            guard panel?.isVisible ?? false, closeTask == nil else { return }
            model.visible = false
            closeTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let self else { return }
                if self.model.items.isEmpty { self.panel?.orderOut(nil) }
                self.closeTask = nil
            }
            return
        }
        closeTask?.cancel(); closeTask = nil
        let p = panel ?? makePanel()
        panel = p
        place(p)
        if !p.isVisible { p.orderFrontRegardless() }
        Task { @MainActor [model] in model.visible = true }
        if followTask == nil {
            // Arama baloncugu acilip kapaninca altina dizilmek icin konumu yakin takip et.
            followTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, let p = self.panel, p.isVisible else { return }
                    self.place(p)
                }
            }
        }
    }

    private func place(_ p: NSPanel) {
        let n = min(model.items.count, AktarBubbleModel.maxCards)
        let chip = model.items.count > AktarBubbleModel.maxCards ? Self.chipHeight + Space.sm : 0
        let height = CGFloat(n) * (Self.cardHeight + Space.sm) + chip
        let size = NSSize(width: Self.width, height: max(height, Self.cardHeight))
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = screen?.frame ?? visible
        var top = min(frame.maxY - 44, visible.maxY - 4)
        if let call = CallBubbleController.shared.visibleFrame { top = min(top, call.minY - Space.sm) }
        let origin = NSPoint(x: visible.maxX - Self.width - Self.margin, y: top - size.height)
        let target = NSRect(origin: origin, size: size)
        if p.frame != target { p.setFrame(target, display: true) }
    }

    private func makePanel() -> NSPanel {
        let p = BubblePanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.cardHeight),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false   // her kartin cami kendi golgesini verir
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: AktarBubbleRoot(model: model, ctl: self).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: Self.width, height: Self.cardHeight)
        p.contentView = host
        return p
    }

    // MARK: Eylemler

    func accept(_ item: AktarBubbleItem) {
        switch item.kind {
        case .aktar: AktarModel.shared.respond(item.key, accept: true)
        case .tarayiciIzin: BrowserModel.shared.respondClient(item.key, allow: true)
        case .tarayiciTeklif: BrowserModel.shared.respondOffer(item.key, accept: true)
        }
        refresh()
    }

    func reject(_ item: AktarBubbleItem) {
        switch item.kind {
        case .aktar: AktarModel.shared.respond(item.key, accept: false)
        case .tarayiciIzin: BrowserModel.shared.respondClient(item.key, allow: false)
        case .tarayiciTeklif: BrowserModel.shared.respondOffer(item.key, accept: false)
        }
        refresh()
    }

    /// Esc: bekleyen kartlari yalniz gizler (kayit panelde bekler); suren / biten kartlar kalir.
    func hideAll() {
        for i in model.items where i.phase == .bekliyor { hidden.insert(i.id) }
        refresh()
    }

    func reveal(_ item: AktarBubbleItem) {
        switch item.kind {
        case .aktar:
            if let r = AktarModel.shared.records.first(where: { $0.id == item.key }) { AktarModel.shared.reveal(r) }
        case .tarayiciTeklif:
            if let a = BrowserModel.shared.activity.first(where: { $0.id == item.key }) { BrowserModel.shared.reveal(a) }
        case .tarayiciIzin: break
        }
        tracked.remove(item.id)
        refresh()
    }
}
