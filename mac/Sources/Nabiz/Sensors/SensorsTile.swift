// "Sensörler" karosu: en yüksek + ortalama sıcaklık, fan, güç; ayrıntı açılır liste. Okunamayan değer `--`.
import SwiftUI
import NabizCore

struct SensorsTile: View {
    let sensors: SensorReadings
    @State private var expanded = false

    var body: some View {
        VStack(spacing: Space.sm) {
            HStack {
                TileTitle(text: String(localized: "Sensörler"))
                Spacer()
                Button {
                    withAnimation(Motion.spring) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(Palette.textTertiary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? String(localized: "Ayrıntıyı gizle") : String(localized: "Ayrıntıyı göster"))
            }
            StatRow(label: String(localized: "Sıcaklık (en yüksek)"), value: Format.celsius(sensors.maxTemp),
                    critical: (sensors.maxTemp ?? 0) >= AlertEngine.macKritik)
            StatRow(label: String(localized: "Sıcaklık (ortalama)"), value: Format.celsius(sensors.avgTemp))
            // Fansız Mac'te satır hiç görünmez.
            if !sensors.fans.isEmpty {
                StatRow(label: String(localized: "Fan"), value: sensors.fans.map { "\($0)" }.joined(separator: " / ") + " rpm")
            }
            StatRow(label: String(localized: "Güç"), value: Format.watts(sensors.systemW))
            if expanded {
                Rectangle().fill(Palette.separator).frame(height: 1)
                StatRow(label: String(localized: "CPU sıcaklığı"), value: Format.celsius(sensors.cpuC))
                StatRow(label: String(localized: "GPU sıcaklığı"), value: Format.celsius(sensors.gpuC))
                StatRow(label: String(localized: "SoC sıcaklığı"), value: Format.celsius(sensors.socC))
                StatRow(label: String(localized: "Pil sıcaklığı"), value: Format.celsius(sensors.batteryC))
                ForEach(Array(sensors.fans.enumerated()), id: \.offset) { i, rpm in
                    StatRow(label: String(localized: "Fan \(i + 1)"), value: Format.rpm(rpm))
                }
                StatRow(label: String(localized: "CPU gücü"), value: Format.watts(sensors.cpuW))
                StatRow(label: String(localized: "GPU gücü"), value: Format.watts(sensors.gpuW))
                StatRow(label: sensors.batteryW.map { $0 < 0 ? String(localized: "Pil gücü (boşalıyor)") : String(localized: "Pil gücü (şarj)") } ?? String(localized: "Pil gücü"),
                        value: Format.watts(sensors.batteryW.map(abs)))
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
    }
}
