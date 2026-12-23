// Panel karolari: halka karo, cekirdek cubuklari, satir.
import SwiftUI
import NabizCore

struct TileTitle: View {
    let text: String
    var body: some View {
        Text(text).tileLabel().lineLimit(1)
    }
}

/// Halka gosterge karosu: 58 pt halka, ortada buyuk yuvarlak rakam, altta etiket ve alt bilgi.
/// fraction nil ise bos halka ve "--". Durum yalniz renkle anlatilmaz: sarjda simsek + metin.
struct RingTile: View {
    let title: String
    let fraction: Double?
    let value: String
    var detail: String? = nil
    var critical = false
    var warning = false
    var bolt = false

    private var tint: Color { bolt ? Palette.success : Palette.tint(critical: critical, warning: warning) }

    var body: some View {
        VStack(spacing: Space.sm) {
            RingGauge(fraction: fraction, tint: tint, size: 58, lineWidth: 6) {
                Text(value)
                    .font(NabizFont.ringValue)
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .contentTransition(.numericText(value: (fraction ?? 0) * 100))
                    .animation(.smooth, value: value)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 2) {
                TileTitle(text: title)
                HStack(spacing: 3) {
                    if bolt { Image(systemName: "bolt.fill").foregroundStyle(Palette.success) }
                    else if critical { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.critical) }
                    Text(detail ?? " ").lineLimit(1).truncationMode(.middle)
                }
                .font(NabizFont.caption)
                .foregroundStyle(Palette.textTertiary)
            }
        }
        .padding(.top, 14).padding(.horizontal, Space.md).padding(.bottom, Space.md)
        .frame(maxWidth: .infinity)
        .glassTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Ortak halka: iz + duz renkli ilerleme (yuvarlak uc), ortada icerik.
struct RingGauge<Center: View>: View {
    let fraction: Double?
    var tint: Color = Palette.accent
    var size: CGFloat = 58
    var lineWidth: CGFloat = 6
    @ViewBuilder var center: Center

    var body: some View {
        let f = CGFloat(min(1, max(0, fraction ?? 0)))
        ZStack {
            Circle().stroke(Palette.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: f)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Bos degerde yuvarlak uc nokta cizmesin.
                .opacity(f > 0.001 ? 1 : 0)
                .animation(Motion.ring, value: f)
            center
        }
        .frame(width: size, height: size)
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var critical = false
    var body: some View {
        HStack(spacing: Space.sm) {
            Text(label).foregroundStyle(Palette.textSecondary)
            Spacer(minLength: Space.sm)
            if critical { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.critical) }
            Text(value).monospacedDigit().foregroundStyle(critical ? Palette.critical : Palette.text)
                .contentTransition(.numericText()).animation(.smooth, value: value)
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .combine)
    }
}

/// Cekirdek basina ince dikey cubuk, tek satir: once performans (P), sonra verimlilik (E, soluk).
struct CoreBars: View {
    let cpu: CPUStats?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                TileTitle(text: String(localized: "CPU çekirdekleri"))
                Spacer(minLength: Space.sm)
                if let cpu, let p = cpu.perfCores, let e = cpu.effCores, p + e == cpu.cores.count, p > 0, e > 0 {
                    Text("P \(p) · E \(e)").font(NabizFont.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            if let cpu, !cpu.cores.isEmpty {
                let bars = ordered(cpu)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { _, b in
                        CoreBar(value: b.value, efficiency: b.efficiency)
                    }
                }
                .frame(height: 34, alignment: .bottom)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Çekirdek kullanımı")
                .accessibilityValue(bars.map { Dil.yuzde($0.value) }.joined(separator: ", "))
            } else {
                Text(Format.missing).foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile()
    }

    private struct Bar { var value: Int; var efficiency: Bool }

    /// Apple Silicon'da host_processor_info once verimlilik (E), sonra performans (P) cekirdeklerini verir.
    private func ordered(_ cpu: CPUStats) -> [Bar] {
        if let p = cpu.perfCores, let e = cpu.effCores, p + e == cpu.cores.count, p > 0, e > 0 {
            return cpu.cores[e...].map { Bar(value: $0, efficiency: false) }
                + cpu.cores[..<e].map { Bar(value: $0, efficiency: true) }
        }
        return cpu.cores.map { Bar(value: $0, efficiency: false) }
    }
}

/// Ince cubuk: alttan yukselen dolum. >= %75 uyari, >= %90 kritik, normalde vurgu (E cekirdekte soluk).
private struct CoreBar: View {
    let value: Int
    var efficiency = false
    private let height: CGFloat = 34
    var body: some View {
        let v = CGFloat(min(100, max(0, value)))
        let tint: Color = value >= 90 ? Palette.critical : (value >= 75 ? Palette.warning : Palette.accent)
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(tint.opacity(value >= 75 ? 1 : (efficiency ? 0.45 : 0.85)))
            .frame(maxWidth: .infinity)
            .frame(height: max(3, height * v / 100))
            .animation(Motion.ring, value: value)
    }
}

// MARK: Gecmis grafigi

/// Alan dolgulu (%15) cizgi; son nokta vurgulu. xs/ys 0...1; x = zaman (sagda simdi).
struct AreaLine: View {
    let points: [CGPoint]
    var tint: Color = Palette.accent
    var showsDot = true

    var body: some View {
        Canvas { ctx, size in
            guard points.count >= 2 else { return }
            let mapped = points.map { CGPoint(x: $0.x * size.width, y: size.height - $0.y * size.height) }
            var line = Path()
            line.move(to: mapped[0])
            for p in mapped.dropFirst() { line.addLine(to: p) }
            var area = line
            area.addLine(to: CGPoint(x: mapped.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: mapped[0].x, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .color(tint.opacity(0.15)))
            ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            if showsDot, let l = mapped.last {
                ctx.fill(Path(ellipseIn: CGRect(x: l.x - 3, y: l.y - 3, width: 6, height: 6)), with: .color(tint))
            }
        }
    }
}

/// "Son 10 dk": CPU ve bellek sparkline + ag icin ince ikili cizgi. Veri yoksa gizli.
struct HistoryTile: View {
    let points: [HistoryPoint]

    var body: some View {
        if points.count >= 2 {
            let end = points.last!.ts
            // Veri 10 dk'dan azsa mevcut araligi tam genislige yay (yeni acilista grafik koseye sikismasin).
            let span = min(MonitorModel.historySeconds, max(60, end - points.first!.ts))
            let x: (HistoryPoint) -> CGFloat = { CGFloat(max(0, min(1, 1 - (end - $0.ts) / span))) }
            VStack(alignment: .leading, spacing: 8) {
                TileTitle(text: String(localized: "Son 10 dk"))
                HStack(spacing: 10) {
                    series("CPU", points.compactMap { p in p.cpu.map { (p, Double($0) / 100) } }, x: x)
                    series(String(localized: "Bellek"), points.compactMap { p in p.mem.map { (p, $0) } }, x: x)
                }
                netLines(x: x)
            }
            .padding(.vertical, 14).padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassTile()
        }
    }

    private func series(_ title: String, _ data: [(HistoryPoint, Double)], x: (HistoryPoint) -> CGFloat) -> some View {
        let last = data.last?.1
        let tint = Palette.tint(critical: (last ?? 0) >= 0.9, warning: (last ?? 0) >= Thresholds.warning)
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(NabizFont.caption).foregroundStyle(Palette.textSecondary)
            AreaLine(points: data.map { CGPoint(x: x($0.0), y: min(1, max(0, $0.1))) }, tint: tint)
                .frame(height: 30)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func netLines(x: (HistoryPoint) -> CGFloat) -> some View {
        let down = points.compactMap { p in p.down.map { (p, Double($0)) } }
        let up = points.compactMap { p in p.up.map { (p, Double($0)) } }
        let peak = max(1024, (down + up).map(\.1).max() ?? 0)
        if down.count >= 2 {
            VStack(alignment: .leading, spacing: 3) {
                Text("Ağ ↓ ↑").font(NabizFont.caption).foregroundStyle(Palette.textSecondary)
                ZStack {
                    AreaLine(points: down.map { CGPoint(x: x($0.0), y: $0.1 / peak) }, tint: Palette.accent, showsDot: false)
                    AreaLine(points: up.map { CGPoint(x: x($0.0), y: $0.1 / peak) }, tint: Palette.textTertiary, showsDot: false)
                }
                .frame(height: 18)
            }
        }
    }
}

// MARK: Surecler ve cihazlar

struct ProcessList: View {
    let processes: [ProcessUsage]
    var body: some View {
        if !processes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                TileTitle(text: String(localized: "Süreçler"))
                ForEach(processes, id: \.pid) { p in
                    HStack {
                        Text(p.name).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text(Dil.yuzde(Int(p.percent.rounded()))).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    }
                    .font(.system(size: 13))
                }
            }
            .padding(.vertical, 14).padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassTile()
        }
    }
}

struct DeviceList: View {
    let devices: [DeviceBattery]
    var body: some View {
        if !devices.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                TileTitle(text: String(localized: "Cihazlar"))
                ForEach(devices, id: \.name) { d in
                    HStack {
                        Text(d.name).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text(Dil.yuzde(d.percent))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(d.percent <= 20 ? Palette.critical : Palette.text)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Palette.fill, in: Capsule(style: .continuous))
                    }
                }
            }
            .padding(.vertical, 14).padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassTile()
        }
    }
}
