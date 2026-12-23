// Panel: 344 pt, ustte "Bu Mac | Telefon | Aktar | AI" hap secici; yukseklik tek yayla (PanelHeightDriver). Tasarim: docs/tasarim-sistemi.html "Mac menu paneli".
import SwiftUI
import NabizCore

private enum PanelTab: String, CaseIterable {
    case mac = "Bu Mac"
    case phone = "Telefon"
    case aktar = "Aktar"
    case ai = "AI"

    /// Gosterilen ad (rawValue Turkce kaynak anahtari olarak kalir).
    var ad: String {
        switch self {
        case .mac: String(localized: "Bu Mac")
        case .phone: String(localized: "Telefon")
        case .aktar: String(localized: "Aktar")
        case .ai: "AI"
        }
    }
}

struct PanelView: View {
    var model: MonitorModel
    @State private var tab: PanelTab = .mac
    @State private var dropTargeted = false
    /// Her sekmenin olculen dogal yuksekligi; sekme cizildikce (icerik degisince de) guncellenir.
    @State private var heights: [PanelTab: CGFloat] = [:]
    @State private var sizer = PanelHeightDriver()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ai = AIStore.shared
    private let aktar = AktarModel.shared

    /// AI sekmesi yalniz modul acik ve en az bir saglayici aciksa gorunur.
    private var showAI: Bool { PanelModule.ai.isOn && ai.hasEnabled }
    private var tabs: [PanelTab] { PanelTab.allCases.filter { ($0 != .ai || showAI) && ($0 != .aktar || aktar.enabled) } }

    var body: some View {
        VStack(spacing: Space.md) {
            picker
            // Icerik alani tek yaydan surulur (PanelHeightDriver); pencere ve cam sekil bu yukseklige uyar.
            // Sekme degisince yeni sekmenin dogal yuksekligi hedef olur, gecisle ayni anda baslar.
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .top) {
                    switch shown {
                    case .mac:
                        MacTab(snapshot: model.snapshot, model: model)
                            .measured(.mac, into: $heights)
                            .transition(.directional(forward: false))
                    case .phone:
                        PhoneTab(phone: PhoneModel.shared)
                            .measured(.phone, into: $heights)
                            .transition(.directional(forward: true))
                    case .aktar:
                        AktarTab()
                            .measured(.aktar, into: $heights)
                            .transition(.directional(forward: true))
                    case .ai:
                        AITab()
                            .measured(.ai, into: $heights)
                            .transition(.directional(forward: true))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Yalniz dikeyde kirp: yonlu kayma (16 pt) yanlarda panel boslugunda gorunur kalir.
            .scrollClipDisabled()
            .frame(height: viewport)
            .mask { Rectangle().padding(.horizontal, -Space.md) }
            footer
        }
        .animation(Motion.spring(reduceMotion: reduceMotion), value: shown)
        .padding(Space.md)
        .frame(width: 344)
        .tint(Palette.accent)
        .panelChrome()
        // Dosya birakma: hangi sekmede olursa olsun Aktar'a gider.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard aktar.enabled, !files.isEmpty else { return false }
            tab = .aktar
            aktar.send(files)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted && aktar.enabled {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(4).allowsHitTesting(false)
            }
        }
        .onChange(of: targetViewport, initial: true) { _, h in
            guard let h else { return }
            sizer.move(to: h, animated: !reduceMotion)
        }
        .onAppear { model.panelOpen = true; AIStore.shared.refreshIfStale() }
        .onDisappear { model.panelOpen = false }
    }

    private var limit: CGFloat {
        CGFloat(PanelSizing.limit(visibleHeight: Double(NSScreen.main?.visibleFrame.height ?? 800)))
    }

    /// Secili sekmenin hedef alan yuksekligi; henuz olculmediyse nil (mevcut yukseklik korunur).
    private var targetViewport: CGFloat? {
        heights[shown].map { CGFloat(PanelSizing.viewport(content: Double($0), limit: Double(limit))) }
    }

    /// Cizilen alan: yayin o anki degeri; ilk olcumden once hedef (ya da 0).
    private var viewport: CGFloat { sizer.height ?? targetViewport ?? 0 }

    /// Secili sekme gizlenmisse (AI / Aktar kapatildi) Bu Mac'e doner.
    private var shown: PanelTab { tabs.contains(tab) ? tab : .mac }

    private var picker: some View {
        SlidingPillPicker(options: tabs, selection: shown, title: \.ad, minHeight: 32) { tab = $0 }
    }

    private var footer: some View {
        HStack {
            Button { SettingsWindow.show() } label: {
                Label("Ayarlar", systemImage: "gearshape").labelStyle(.titleAndIcon)
            }
            #if NABIZ_UZAK_MASAUSTU   // Uzak masaustu 1.0'a girmiyor
            Spacer()
            Button { UzakMasaustuPencere.shared.goster() } label: {
                Label("Uzak masaüstü", systemImage: "display").labelStyle(.titleAndIcon)
            }
            .help("Windows bilgisayara bağlantı koduyla bağlan")
            #endif
            Spacer()
            Button { NSApplication.shared.terminate(nil) } label: {
                Label("Çık", systemImage: "power").labelStyle(.titleAndIcon)
            }
        }
        .buttonStyle(PressableStyle())
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Palette.textSecondary)
        .padding(.horizontal, Space.sm)
        .frame(minHeight: 28)
    }
}

private extension View {
    /// Sekmenin dogal yuksekligini (kaydirma icinde, sinirsiz) sozluge yazar.
    func measured(_ tab: PanelTab, into heights: Binding<[PanelTab: CGFloat]>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            if abs((heights.wrappedValue[tab] ?? -1) - h) > 0.5 { heights.wrappedValue[tab] = h }
        }
    }
}

private struct MacTab: View {
    let snapshot: Snapshot?
    let model: MonitorModel

    var body: some View {
        let s = snapshot
        VStack(spacing: Space.sm) {
            if let chip = model.chipName ?? model.modelName {
                HStack {
                    Text([model.modelName, model.chipName].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, Space.sm)
                .accessibilityLabel(chip)
            }
            GlassGroup {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { cpuTile(s); memTile(s) }
                    HStack(spacing: 8) { diskTile(s); fourthTile(s) }
                }
            }
            CoreBars(cpu: s?.cpu)
            if PanelModule.history.isOn { HistoryTile(points: model.history.values) }
            VStack(spacing: Space.sm) {
                // Pil yoksa GPU zaten dorduncu karoda.
                if s?.battery != nil { StatRow(label: "GPU", value: Format.percent(s?.gpu)) }
                StatRow(label: String(localized: "Ağ ↓"), value: Format.speed(s?.net?.down))
                StatRow(label: String(localized: "Ağ ↑"), value: Format.speed(s?.net?.up))
                if let b = s?.battery {
                    StatRow(label: String(localized: "Pil"), value: batteryLine(b), critical: b.level <= 20 && !b.charging)
                    StatRow(label: String(localized: "Pil sağlığı / döngü"), value: "\(Format.percent(b.health)) · \(b.cycles.map(String.init) ?? Format.missing)")
                }
                StatRow(label: String(localized: "Çalışma süresi"), value: Format.duration(seconds: s?.uptime))
            }
            .padding(.vertical, 14).padding(.horizontal, Space.lg)
            .glassTile()
            if PanelModule.sensors.isOn { SensorsTile(sensors: model.extras.sensors) }
            if PanelModule.processes.isOn { ProcessList(processes: model.extras.processes) }
            if PanelModule.devices.isOn { DeviceList(devices: model.devices) }
        }
    }

    private func cpuTile(_ s: Snapshot?) -> some View {
        RingTile(title: "CPU", fraction: s?.cpu.map { Double($0.total) / 100 }, value: Format.percent(s?.cpu?.total),
                 detail: s?.cpu.map { String(localized: "\($0.cores.count) çekirdek") },
                 warning: (s?.cpu?.total ?? 0) >= Int(Thresholds.warning * 100))
    }

    private func memTile(_ s: Snapshot?) -> some View {
        let frac = s?.mem.map { $0.total > 0 ? Double($0.used) / Double($0.total) : 0 }
        let crit = s?.mem?.pressure == "critical"
        return RingTile(title: String(localized: "Bellek"), fraction: frac, value: Format.percent(fraction: frac),
                        detail: s?.mem.map { "\(Format.bytes($0.used)) / \(Format.bytes($0.total))" }, critical: crit,
                        warning: (frac ?? 0) >= Thresholds.warning)
    }

    private func diskTile(_ s: Snapshot?) -> some View {
        let frac = s?.disk.map { $0.total > 0 ? Double($0.used) / Double($0.total) : 0 }
        return RingTile(title: String(localized: "Disk"), fraction: frac, value: Format.percent(fraction: frac),
                        detail: s?.disk.map { String(localized: "\(Format.bytes($0.total - $0.used, base: 1000)) boş") },
                        critical: (frac ?? 0) >= 0.9, warning: (frac ?? 0) >= Thresholds.warning)
    }

    @ViewBuilder
    private func fourthTile(_ s: Snapshot?) -> some View {
        if let b = s?.battery {
            RingTile(title: String(localized: "Pil"), fraction: Double(b.level) / 100, value: Format.percent(b.level),
                     detail: b.charging ? String(localized: "Şarj oluyor") : Format.minutes(b.minutes),
                     critical: b.level <= 20 && !b.charging, bolt: b.charging)
        } else {
            RingTile(title: "GPU", fraction: s?.gpu.map { Double($0) / 100 }, value: Format.percent(s?.gpu))
        }
    }

    private func batteryLine(_ b: BatteryStats) -> String {
        let t = Format.minutes(b.minutes)
        let label = b.charging ? String(localized: "dolmaya") : String(localized: "kaldı")
        return t == Format.missing ? Format.percent(b.level) : "\(Format.percent(b.level)) · \(t) \(label)"
    }
}
