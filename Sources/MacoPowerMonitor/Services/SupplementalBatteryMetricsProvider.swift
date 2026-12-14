import Foundation
import IOKit

struct SupplementalBatteryMetrics: Sendable {
    let designCapacityMah: Int?
    let fullChargeCapacityMah: Int?
    let cycleCount: Int?
    let temperatureCelsius: Double?
    let voltageMillivolts: Int?
    let amperageMilliamps: Int?
    let timeRemainingMinutes: Int?
    let systemInputWatts: Double?
    let batteryPowerWatts: Double?
    let adapterWatts: Int?
    let adapterVoltageMillivolts: Int?
    let adapterCurrentMilliamps: Int?
}

enum SupplementalBatteryMetricsProvider {
    static func currentMetrics() -> SupplementalBatteryMetrics? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let item = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        return metrics(from: item)
    }

    static func metrics(from item: [String: Any]) -> SupplementalBatteryMetrics {
        let battery = item["BatteryData"] as? [String: Any] ?? [:]
        let telemetry = item["PowerTelemetryData"] as? [String: Any] ?? [:]
        let adapter = item["AdapterDetails"] as? [String: Any] ?? [:]
        return SupplementalBatteryMetrics(
            designCapacityMah: item.int("DesignCapacity") ?? battery.int("DesignCapacity"),
            fullChargeCapacityMah: item.int("AppleRawMaxCapacity") ?? battery.int("FullChargeCapacity") ?? battery.int("FccComp1"),
            cycleCount: item.int("CycleCount") ?? battery.int("CycleCount"),
            temperatureCelsius: item.int("Temperature").map { Double($0) / 100 },
            voltageMillivolts: item.int("Voltage"),
            amperageMilliamps: item.int("Amperage"),
            timeRemainingMinutes: item.int("TimeRemaining"),
            systemInputWatts: telemetry.int("SystemPowerIn").map { Double($0) / 1_000 },
            batteryPowerWatts: telemetry.int("BatteryPower").map { Double($0) / 1_000 },
            adapterWatts: adapter.int("Watts"),
            adapterVoltageMillivolts: adapter.int("AdapterVoltage"),
            adapterCurrentMilliamps: adapter.int("Current")
        )
    }

    // System Settings' maximum capacity can differ from the raw capacity ratio.
    static func maximumCapacity() throws -> Double? {
        let data = try CommandRunner.run(executable: "/usr/sbin/system_profiler", arguments: ["SPPowerDataType", "-json"])
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = root?["SPPowerDataType"] as? [[String: Any]]
        let info = items?.first { $0["_name"] as? String == "spbattery_information" }
        let health = info?["sppower_battery_health_info"] as? [String: Any]
        return (health?["sppower_battery_health_maximum_capacity"] as? String)
            .flatMap { Double($0.replacingOccurrences(of: "%", with: "")) }
    }
}

private extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int? {
        (self[key] as? NSNumber)?.intValue
    }
}
