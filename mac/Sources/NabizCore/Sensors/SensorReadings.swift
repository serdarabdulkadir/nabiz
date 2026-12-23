// Sensor olcumleri: sicaklik, fan, guc. Saf veri + toplama mantigi (birim testli); okuma SensorSampler'da.
// Yontemler genel bilinen IOHIDEventSystem / AppleSMC / AppleSmartBattery okumalaridir; baska projeden kopya degildir.
import Foundation

/// Protokol Snapshot `sensor` alani (docs/protokol.md bolum 7). Yalniz Mac yazar; okunamayan alan yazilmaz.
public struct SensorStats: Codable, Sendable, Equatable {
    /// En yuksek sicaklik, santigrat.
    public var sicaklik: Double?
    /// Fan hizlari (rpm); fansiz Mac'te alan yok.
    public var fanRpm: [Int]?
    /// Sistem guc tuketimi, watt.
    public var gucW: Double?
    public init(sicaklik: Double? = nil, fanRpm: [Int]? = nil, gucW: Double? = nil) {
        self.sicaklik = sicaklik; self.fanRpm = fanRpm; self.gucW = gucW
    }
}

/// Panel ayrinti listesi icin tum okumalar.
public struct SensorReadings: Sendable, Equatable {
    public var cpuC: Double?
    public var gpuC: Double?
    public var socC: Double?
    public var batteryC: Double?
    /// rpm; fansiz Mac'te bos.
    public var fans: [Int] = []
    public var systemW: Double?
    public var cpuW: Double?
    public var gpuW: Double?
    /// Pil gucu, watt; sarj olurken pozitif, bosalirken negatif.
    public var batteryW: Double?
    public init() {}

    public var isEmpty: Bool { self == SensorReadings() }

    private var chipTemps: [Double] { [cpuC, gpuC, socC].compactMap { $0 } }
    /// En yuksek yonga sicakligi (CPU/GPU/SoC).
    public var maxTemp: Double? { chipTemps.max() }
    public var avgTemp: Double? { chipTemps.isEmpty ? nil : chipTemps.reduce(0, +) / Double(chipTemps.count) }

    /// Kanal icin ozet; hicbir sey okunamadiysa nil.
    public var stats: SensorStats? {
        let s = SensorStats(sicaklik: maxTemp, fanRpm: fans.isEmpty ? nil : fans, gucW: systemW)
        return s == SensorStats() ? nil : s
    }
}

public enum SensorMath {
    /// GPU sensorleri ("GPU MTR Temp Sensor*"): gecerli olanlarin ortalamasi.
    public static func gpuTemperature(_ r: [(name: String, value: Double)]) -> Double? {
        average(r, matching: { $0.contains("GPU MTR Temp") })
    }
    /// SoC sensorleri ("SOC MTR Temp Sensor*"): gecerli olanlarin ortalamasi.
    public static func socTemperature(_ r: [(name: String, value: Double)]) -> Double? {
        average(r, matching: { $0.contains("SOC MTR Temp") })
    }
    /// Pil sicakligi ("gas gauge battery").
    public static func batteryTemperature(_ r: [(name: String, value: Double)]) -> Double? {
        average(r, matching: { $0.contains("gas gauge battery") })
    }

    private static func average(_ r: [(name: String, value: Double)], matching: (String) -> Bool) -> Double? {
        let v = r.filter { matching($0.name) && $0.value > 1 && $0.value < 150 }.map(\.value)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Gecerli guc (0 < W < 1000); aksi halde nil.
    public static func validWatts(_ w: Double?) -> Double? {
        guard let w, w.isFinite, w > 0, w < 1000 else { return nil }
        return w
    }

    /// AppleSmartBattery: Amperage (mA, isaretli; IORegistry'de 64 bit iki tumleyen olarak gelebilir) ve Voltage (mV) -> watt.
    /// Sarj olurken pozitif. Makul olmayan deger nil.
    public static func batteryWatts(amperageMilliA: Int64?, voltageMilliV: Int64?) -> Double? {
        guard let a = amperageMilliA, let v = voltageMilliV, v > 0, v < 40_000, abs(a) < 20_000 else { return nil }
        return Double(a) * Double(v) / 1_000_000
    }

    /// AppleSmartBattery "Temperature": 0,01 C birimi.
    public static func batteryCelsius(raw: Int64?) -> Double? {
        guard let raw else { return nil }
        let c = Double(raw) / 100
        return c > 0 && c < 100 ? c : nil
    }
}

public extension Format {
    /// 62,4 -> "62 °C"; nil -> "--".
    static func celsius(_ v: Double?) -> String {
        guard let v else { return missing }
        return "\(Int(v.rounded())) °C"
    }
    /// 12,4 -> "12,4 W"; nil -> "--".
    static func watts(_ v: Double?) -> String {
        guard let v else { return missing }
        return String(format: "%.1f W", locale: Dil.locale, v)
    }
    /// 1840 -> "1840 rpm"; nil -> "--".
    static func rpm(_ v: Int?) -> String {
        guard let v else { return missing }
        return "\(v) rpm"
    }
}
