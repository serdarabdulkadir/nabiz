// Sensor okuyucu: IOHID sicakliklari (Apple Silicon), AppleSMC (fan, guc, Intel sicakliklari), AppleSmartBattery.
// Her basarisizlik nil / bos doner, cokmez.
import Foundation
import IOKit

public enum SensorSampler {
    public static func read() -> SensorReadings {
        var r = SensorReadings()
        let hid = HIDSensors.readAll()
        r.cpuC = ThermalMath.cpuTemperature(hid)
        r.gpuC = SensorMath.gpuTemperature(hid)
        r.socC = SensorMath.socTemperature(hid)
        r.batteryC = SensorMath.batteryTemperature(hid)

        if let smc = SMC() {
            defer { smc.close() }
            // Intel Mac'te HID sensoru yoktur: SMC sicaklik anahtarlari.
            if r.cpuC == nil { r.cpuC = firstTemp(smc, ["TC0P", "TC0D", "TC0E", "TC0F"]) }
            if r.gpuC == nil { r.gpuC = firstTemp(smc, ["TG0P", "TG0D"]) }
            if let n = smc.read("FNum"), n >= 1 {
                for i in 0..<min(Int(n), 4) {
                    if let rpm = smc.read("F\(i)Ac"), rpm >= 0, rpm < 20000 { r.fans.append(Int(rpm.rounded())) }
                }
            }
            r.systemW = firstWatts(smc, ["PSTR"])
            r.cpuW = firstWatts(smc, ["PCPC", "PC0C"])
            r.gpuW = firstWatts(smc, ["PCPG", "PG0C"])
        }

        let bat = batteryRegistry()
        r.batteryW = SensorMath.batteryWatts(amperageMilliA: bat.amperage, voltageMilliV: bat.voltage)
        if r.batteryC == nil { r.batteryC = SensorMath.batteryCelsius(raw: bat.temperature) }
        return r
    }

    private static func firstTemp(_ smc: SMC, _ keys: [String]) -> Double? {
        for k in keys { if let v = smc.read(k), v > 1, v < 150 { return v } }
        return nil
    }

    private static func firstWatts(_ smc: SMC, _ keys: [String]) -> Double? {
        for k in keys { if let w = SensorMath.validWatts(smc.read(k)) { return w } }
        return nil
    }

    private static func batteryRegistry() -> (amperage: Int64?, voltage: Int64?, temperature: Int64?) {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return (nil, nil, nil) }   // masaustu Mac
        defer { IOObjectRelease(svc) }
        func int(_ key: String) -> Int64? {
            guard let p = IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let n = p as? NSNumber else { return nil }
            return n.int64Value
        }
        // "Amperage" bazi surumlerde UInt64 iki tumleyen: int64Value ayni bit desenini verir.
        return (int("Amperage") ?? int("InstantAmperage"), int("Voltage"), int("Temperature"))
    }
}
