// Mac'e ozel ek olcumler (protokol Snapshot'inin disinda): surecler, sicaklik, fan. Ana is parcacigi disinda.
import Foundation

public struct MacExtras: Sendable, Equatable {
    public var processes: [ProcessUsage] = []
    /// Sicaklik, fan, guc ayrintisi; okunamayan alan nil / bos.
    public var sensors = SensorReadings()
    public var temperature: Double? { sensors.cpuC }
    public var fans: [Int] { sensors.fans }
    public init() {}
}

public actor ExtrasSampler {
    private let processSampler = ProcessSampler()
    public init() {}

    public func sample(processes: Bool, sensors: Bool) async -> MacExtras {
        var e = MacExtras()
        if processes { e.processes = await processSampler.sample(limit: 5) }
        if sensors {
            e.sensors = SensorSampler.read()
        }
        return e
    }
}
