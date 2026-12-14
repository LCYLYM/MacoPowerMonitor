import Foundation

struct ProcessEnergyStat: Identifiable, Sendable {
    let pid: Int
    let command: String
    let cpuPercent: Double
    let powerScore: Double
    let memoryText: String

    var id: Int { pid }

    var primaryScoreText: String {
        if powerScore > 0 {
            return String(format: "%.1f power", powerScore)
        }

        return String(format: "%.1f%% CPU", cpuPercent)
    }
}

enum ProcessEnergyStatsProvider {
    static func currentStats(limit: Int = 4) throws -> [ProcessEnergyStat] {
        let data = try CommandRunner.run(
            executable: "/usr/bin/top",
            arguments: ["-l", "2", "-s", "1", "-n", "12", "-o", "power", "-stats", "pid,command,cpu,mem,power"]
        )

        let output = String(decoding: data, as: UTF8.self)
        let rows = output.split(separator: "\n").map(String.init)
        guard let headerIndex = rows.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("PID") }) else {
            return []
        }

        return Array(rows
            .dropFirst(headerIndex + 1)
            .compactMap(parseRow(_:))
            .filter { $0.command != "top" && $0.command != "MacoPowerMonitor" }
            .sorted { lhs, rhs in
                if lhs.powerScore == rhs.powerScore {
                    return lhs.cpuPercent > rhs.cpuPercent
                }
                return lhs.powerScore > rhs.powerScore
            }.prefix(limit))
    }

    static func parseRow(_ row: String) -> ProcessEnergyStat? {
        let parts = row.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 5,
              let pid = Int(parts[0]),
              let cpu = Double(parts[parts.count - 3]),
              let power = Double(parts[parts.count - 1]) else {
            return nil
        }

        return ProcessEnergyStat(
            pid: pid,
            command: parts[1..<(parts.count - 3)].joined(separator: " "),
            cpuPercent: cpu,
            powerScore: power,
            memoryText: String(parts[parts.count - 2])
        )
    }
}
