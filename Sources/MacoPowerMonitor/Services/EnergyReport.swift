import Foundation

enum ActivityMetric: String, CaseIterable, Sendable {
    case cpu = "CPU"
    case writes = "写入"
    case wakes = "唤醒"

    func value(_ activity: AppActivity) -> UInt64 {
        switch self {
        case .cpu: activity.cpuMS
        case .writes: activity.writes
        case .wakes: activity.wakes
        }
    }

    func format(_ activity: AppActivity, seconds: Double) -> String {
        switch self {
        case .cpu: return String(format: "%.1f%%", Double(activity.cpuMS) / max(seconds, 1) / 10)
        case .writes: return ByteCountFormatter.string(fromByteCount: Int64(clamping: activity.writes), countStyle: .file)
        case .wakes: return activity.wakes.formatted() + " 次"
        }
    }

    var hint: String {
        switch self {
        case .cpu: "有应用记录时段的平均 CPU 占用，100% 为一个核心"
        case .writes: "系统计入进程的磁盘写入字节数"
        case .wakes: "进程中断唤醒次数，与 Mac 睡眠唤醒次数无关"
        }
    }
}

struct PowerPeriod: Sendable, Identifiable {
    let id: Date
    var seconds: Double = 0
    var delta: Double = 0
    var wattSeconds: Double = 0
    var measuredSeconds: Double = 0

    var average: Double? { measuredSeconds > 0 ? wattSeconds / measuredSeconds : nil }
    var drainPerHour: Double? { seconds >= 600 ? -delta * 3_600 / seconds : nil }

    mutating func add(previous: HistorySample, sample: HistorySample) {
        let duration = sample.timestamp.timeIntervalSince(previous.timestamp)
        seconds += duration
        delta += (sample.batteryLevel - previous.batteryLevel) * 100
        let watts = sample.source == .battery ? sample.batteryPowerWatts.map { -$0 } : sample.systemPowerWatts
        if let watts, watts > 0 {
            measuredSeconds += duration
            wattSeconds += watts * duration
        }
    }
}

struct EnergyReport: Sendable {
    var total: PowerPeriod
    var periods: [PowerPeriod] = []
    var apps = [String: AppActivity]()
    var coveredSeconds: Double = 0
    var damaged = 0

    struct Query: Hashable, Sendable {
        var source: PowerSourceKind = .battery
        var range: ChartTimeRange = .twentyFourHours
        var hour: Date?
        let end: Date

        func matches(_ sample: HistorySample, calendar: Calendar) -> Bool {
            sample.source == source && sample.timestamp <= end &&
            sample.timestamp > end.addingTimeInterval(-range.interval) &&
            (hour == nil || calendar.dateInterval(of: .hour, for: sample.timestamp)?.start == hour)
        }
    }

    static func build(_ samples: [HistorySample], query: Query) throws -> Self {
        let calendar = Calendar.current
        let start = query.end.addingTimeInterval(-query.range.interval)
        var report = Self(total: PowerPeriod(id: start))
        var periods: [Date: PowerPeriod] = [:]
        for (previous, sample) in zip(samples, samples.dropFirst()) {
            try Task.checkCancellation()
            guard query.matches(sample, calendar: calendar) else { continue }
            // Attribute each interval once, to the hour containing its end.
            let duration = sample.timestamp.timeIntervalSince(previous.timestamp)
            if sample.segmentStart != true, previous.source == sample.source,
               previous.timestamp >= start, duration > 0,
               duration <= (sample.segmentStart == nil ? 90 : 660),
               let hour = calendar.dateInterval(of: .hour, for: sample.timestamp)?.start {
                report.total.add(previous: previous, sample: sample)
                periods[hour, default: PowerPeriod(id: hour)].add(previous: previous, sample: sample)
            }
            guard let data = sample.activity else { continue }
            guard let interval = try? ActivityInterval.unpack(data), interval.start < sample.timestamp else {
                report.damaged += 1
                continue
            }
            guard interval.start >= start else { continue }
            report.coveredSeconds += sample.timestamp.timeIntervalSince(interval.start)
            for (name, activity) in interval.apps {
                report.apps[name, default: AppActivity()].add(activity)
            }
        }
        report.periods = periods.values.sorted { lhs, rhs in
            if query.source == .battery && lhs.delta != rhs.delta { return lhs.delta < rhs.delta }
            return (lhs.average ?? 0) > (rhs.average ?? 0)
        }
        return report
    }

    func ranked(by metric: ActivityMetric) -> [(key: String, value: AppActivity)] {
        apps.filter { metric.value($0.value) > 0 }.sorted {
            let a = metric.value($0.value), b = metric.value($1.value)
            return a == b ? $0.key < $1.key : a > b
        }
    }

    // One power row per sample and a separate row per active application interval.
    // Keep the export bounded even for a full ten-day selection.
    static func export(_ samples: [HistorySample], query: Query, to url: URL) throws {
        let calendar = Calendar.current
        let format = ISO8601DateFormatter()
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        var buffer = Data("\u{FEFF}type,end_utc,source,battery_percent,input_w,battery_w,current_ma,start_utc,app,cpu_ms,write_bytes,interrupt_wakeups\r\n".utf8)
        try Data().write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        let handle = try FileHandle(forWritingTo: temp)
        do {
            for sample in samples where query.matches(sample, calendar: calendar) {
                let end = format.string(from: sample.timestamp)
                let source = sample.source.rawValue
                let input = sample.systemPowerWatts.map { String($0) } ?? ""
                let flow = sample.batteryPowerWatts.map { String($0) } ?? ""
                let current = sample.amperageMilliamps.map(String.init) ?? ""
                buffer.append(contentsOf: "power,\(end),\(source),\(sample.batteryLevel * 100),\(input),\(flow),\(current),,,,,\r\n".utf8)
                if let data = sample.activity {
                    let interval = try ActivityInterval.unpack(data)
                    guard interval.start >= query.end.addingTimeInterval(-query.range.interval) else { continue }
                    let start = format.string(from: interval.start)
                    for (app, values) in interval.apps.sorted(by: { $0.key < $1.key }) {
                        var safe = app.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "\"\"")
                        if let first = safe.first, "=+-@".contains(first) { safe = "'" + safe }
                        buffer.append(contentsOf: "app,\(end),\(source),,,,,\(start),\"\(safe)\",\(values.cpuMS),\(values.writes),\(values.wakes)\r\n".utf8)
                    }
                }
                if buffer.count >= 262_144 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            try handle.write(contentsOf: buffer)
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }
}
