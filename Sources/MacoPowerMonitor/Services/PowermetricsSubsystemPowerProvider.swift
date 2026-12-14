import Foundation

struct SubsystemPowerMetrics: Sendable {
    let cpuWatts: Double?
    let gpuWatts: Double?
    let aneWatts: Double?
}

struct PowermetricsSubsystemPowerProvider: Sendable {
    static let shared = PowermetricsSubsystemPowerProvider()
    static let autoAttemptDefaultsKey = "powermetrics.autoAttempt"

    func refreshInteractively() throws -> SubsystemPowerMetrics {
        let appleScript = """
        do shell script "/usr/bin/powermetrics --samplers cpu_power,gpu_power,ane_power -n 1 -f plist | /usr/bin/base64" with administrator privileges
        """
        let data = try CommandRunner.run(executable: "/usr/bin/osascript", arguments: ["-e", appleScript])
        let base64 = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = Data(base64Encoded: base64) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        return try parseMetrics(from: decoded)
    }

    func fetchMetrics() throws -> SubsystemPowerMetrics {
        let data = try CommandRunner.run(
            executable: "/usr/bin/sudo",
            arguments: ["-n", "/usr/bin/powermetrics", "--samplers", "cpu_power,gpu_power,ane_power", "-n", "1", "-f", "plist"]
        )

        return try parseMetrics(from: data)
    }

    private func parseMetrics(from data: Data) throws -> SubsystemPowerMetrics {
        let chunks = data.split(separator: 0)
        guard let first = chunks.first,
              let plist = try PropertyListSerialization.propertyList(from: Data(first), options: [], format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let cpuWatts = extractWatts(from: plist, matching: ["cpu"])
        let gpuWatts = extractWatts(from: plist, matching: ["gpu"])
        let aneWatts = extractWatts(from: plist, matching: ["ane"])

        guard cpuWatts != nil || gpuWatts != nil || aneWatts != nil else { throw CocoaError(.fileReadCorruptFile) }
        return SubsystemPowerMetrics(cpuWatts: cpuWatts, gpuWatts: gpuWatts, aneWatts: aneWatts)
    }

    private func extractWatts(from object: Any, matching keywords: [String]) -> Double? {
        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                let loweredKey = key.lowercased()
                if keywords.allSatisfy(loweredKey.contains),
                   loweredKey.contains("power") {
                    if let number = value as? Double {
                        return number
                    }
                    if let number = value as? Int {
                        return Double(number)
                    }
                }

                if let nested = extractWatts(from: value, matching: keywords) {
                    return nested
                }
            }
        }

        if let array = object as? [Any] {
            for value in array {
                if let nested = extractWatts(from: value, matching: keywords) {
                    return nested
                }
            }
        }

        return nil
    }
}
