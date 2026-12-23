import Testing
import Foundation
@testable import NabizCore

@Suite struct SensorTests {
    @Test func smcTurDonusumleri() {
        #expect(SMCDecode.value(type: "fpe2", bytes: [0x0F, 0xA0]) == 1000)     // 4000 / 4
        #expect(SMCDecode.value(type: "sp78", bytes: [0xFF, 0x00]) == -1)       // iki tumleyen
        #expect(SMCDecode.value(type: "sp78", bytes: [0x19, 0x80]) == 25.5)
        #expect(SMCDecode.value(type: "flt ", bytes: [0x00, 0x00, 0x48, 0x42]) == 50)   // 50.0 little-endian
        #expect(SMCDecode.value(type: "flt ", bytes: [0xFF, 0xFF, 0xFF, 0x7F]) == nil)  // NaN
        #expect(SMCDecode.value(type: "ui16", bytes: [0x01, 0x00]) == 256)
        #expect(SMCDecode.value(type: "ui32", bytes: [0, 0, 1, 0]) == 256)
        #expect(SMCDecode.value(type: "fpe2", bytes: [0x10]) == nil)
    }

    @Test func sensorSiniflama() {
        let r: [(name: String, value: Double)] = [
            ("PMU tdie1", 60), ("PMU tdie2", 64), ("GPU MTR Temp Sensor1", 50), ("GPU MTR Temp Sensor2", 54),
            ("SOC MTR Temp Sensor0", 45), ("gas gauge battery", 31.5), ("NAND CH0 temp", 35), ("GPU MTR Temp Sensor3", -274),
        ]
        #expect(ThermalMath.cpuTemperature(r) == 64)
        #expect(SensorMath.gpuTemperature(r) == 52)
        #expect(SensorMath.socTemperature(r) == 45)
        #expect(SensorMath.batteryTemperature(r) == 31.5)
        #expect(SensorMath.gpuTemperature([]) == nil)
    }

    @Test func gucVePilDonusumu() {
        #expect(SensorMath.validWatts(12.5) == 12.5)
        #expect(SensorMath.validWatts(0) == nil)
        #expect(SensorMath.validWatts(5000) == nil)
        #expect(SensorMath.validWatts(nil) == nil)
        #expect(SensorMath.batteryWatts(amperageMilliA: 2000, voltageMilliV: 12000) == 24)
        #expect(SensorMath.batteryWatts(amperageMilliA: -1000, voltageMilliV: 12000) == -12)
        #expect(SensorMath.batteryWatts(amperageMilliA: nil, voltageMilliV: 12000) == nil)
        #expect(SensorMath.batteryWatts(amperageMilliA: 999_999, voltageMilliV: 12000) == nil)
        #expect(SensorMath.batteryCelsius(raw: 3050) == 30.5)
        #expect(SensorMath.batteryCelsius(raw: 0) == nil)
        #expect(SensorMath.batteryCelsius(raw: nil) == nil)
    }

    @Test func ozetVeEksikSensor() {
        var r = SensorReadings()
        #expect(r.isEmpty && r.stats == nil && r.maxTemp == nil && r.avgTemp == nil)
        #expect(Format.celsius(r.maxTemp) == "--")
        #expect(Format.watts(r.systemW) == "--")
        #expect(Format.rpm(nil) == "--")
        r.cpuC = 60; r.gpuC = 50; r.socC = 40; r.batteryC = 99
        #expect(r.maxTemp == 60)
        #expect(r.avgTemp == 50)           // pil dahil degil
        #expect(r.stats == SensorStats(sicaklik: 60, fanRpm: nil, gucW: nil))   // fansiz: fanRpm yok
        r.fans = [1800, 1900]; r.systemW = 12.34
        #expect(r.stats == SensorStats(sicaklik: 60, fanRpm: [1800, 1900], gucW: 12.34))
        #expect(Format.celsius(61.6) == "62 °C")
        #expect(Format.watts(12.34) == "12,3 W")
    }

    @Test func snapshotYeniAlanla() throws {
        let snap = Snapshot(ts: 1, sensor: SensorStats(sicaklik: 71.5, fanRpm: [1200], gucW: 9.5))
        let data = try JSONEncoder().encode(snap)
        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        #expect(back == snap)
        // Eksik alanlar yazilmaz.
        let bare = try JSONEncoder().encode(Snapshot(ts: 2, sensor: SensorStats(sicaklik: 50)))
        let json = String(decoding: bare, as: UTF8.self)
        #expect(json.contains("sicaklik") && !json.contains("fanRpm") && !json.contains("gucW"))
        // Eski surumden gelen sensor'suz Snapshot cozulur.
        let old = try JSONDecoder().decode(Snapshot.self, from: Data(#"{"ts":3}"#.utf8))
        #expect(old.sensor == nil)
        let raw = try JSONDecoder().decode(Snapshot.self, from: Data(#"{"ts":4,"sensor":{"sicaklik":88.0,"fanRpm":[2000],"gucW":14.5}}"#.utf8))
        #expect(raw.sensor == SensorStats(sicaklik: 88, fanRpm: [2000], gucW: 14.5))
    }

    @Test func macSicaklikUyarisi() {
        var e = AlertEngine(config: AlertConfig(rules: [
            AlertKey(.macSicak, .mac): AlertRuleConfig(on: true, esik: 85, sureDk: 0),
        ]))
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(AlertRuleID.macSicak.uygulanir(.mac) && !AlertRuleID.macSicak.uygulanir(.telefon))
        let cool = Snapshot(ts: 1, sensor: SensorStats(sicaklik: 70))
        #expect(e.evaluate(snapshot: cool, subject: .mac, deviceName: "Mac", now: now).isEmpty)
        let hot = Snapshot(ts: 2, sensor: SensorStats(sicaklik: 86))
        let f = e.evaluate(snapshot: hot, subject: .mac, deviceName: "Mac", now: now)
        #expect(f.count == 1 && f[0].metin == "Sıcaklık 86°C.")
        // Sensor yoksa durum degismez, bildirim yok.
        #expect(e.evaluate(snapshot: Snapshot(ts: 3), subject: .mac, deviceName: "Mac", now: now.addingTimeInterval(3600)).isEmpty)
        var e2 = AlertEngine(config: AlertConfig(rules: [AlertKey(.macSicak, .mac): AlertRuleConfig(on: true, esik: 85, sureDk: 0)]))
        let crit = e2.evaluate(snapshot: Snapshot(ts: 4, sensor: SensorStats(sicaklik: 96)), subject: .mac, deviceName: "Mac", now: now)
        #expect(crit.first?.metin == "Sıcaklık kritik: 96°C.")
    }
}
