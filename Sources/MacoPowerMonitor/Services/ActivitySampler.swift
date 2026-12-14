import Darwin
import Foundation

struct AppActivity: Codable, Sendable, Equatable {
    var cpuMS: UInt64 = 0
    var writes: UInt64 = 0
    var wakes: UInt64 = 0

    enum CodingKeys: String, CodingKey { case cpuMS = "c", writes = "w", wakes = "i" }

    mutating func add(_ other: Self) {
        cpuMS += other.cpuMS
        writes += other.writes
        wakes += other.wakes
    }
}

struct ActivityInterval: Codable, Sendable {
    let start: Date
    let apps: [String: AppActivity]

    func packed() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        return try (data as NSData).compressed(using: .lzfse) as Data
    }

    static func unpack(_ data: Data) throws -> Self {
        let json = try (data as NSData).decompressed(using: .lzfse)
        return try JSONDecoder().decode(Self.self, from: json as Data)
    }
}

// Process identity includes kernel start time. Never persist paths, arguments or PIDs.
struct ActivityBaseline: Sendable {
    struct Counters: Sendable {
        let start: UInt64
        let name: String
        let cpu: UInt64
        let writes: UInt64
        let wakes: UInt64
    }

    let date: Date
    let source: PowerSourceKind
    let ticks: UInt64
    let processes: [Int32: Counters]

    static let tickMS: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1_000_000
    }()

    static func capture(at date: Date, source: PowerSourceKind, previous: Self?) throws -> Self {
        var pids = [Int32](repeating: 0, count: max(64, Int(proc_listallpids(nil, 0)) + 64))
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { throw CocoaError(.fileReadUnknown) }
        var processes = [Int32: Counters]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let ticks = mach_absolute_time()
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard result == 0 else { continue }
            let name: String
            if let old = previous?.processes[pid], old.start == info.ri_proc_start_abstime {
                name = old.name
            } else {
                let length = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
                guard length > 0 else { continue }
                name = appName(path: String(decoding: buffer.prefix(Int(length)), as: UTF8.self))
            }
            processes[pid] = Counters(start: info.ri_proc_start_abstime, name: name,
                                      cpu: info.ri_user_time + info.ri_system_time,
                                      writes: info.ri_diskio_byteswritten, wakes: info.ri_interrupt_wkups)
        }
        guard !processes.isEmpty else { throw CocoaError(.fileReadNoPermission) }
        return Self(date: date, source: source, ticks: ticks, processes: processes)
    }

    static func appName(path: String) -> String {
        let components = path.split(separator: "/")
        if let app = components.first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        return String(components.last ?? "Unknown")
    }

    func interval(since previous: Self) -> ActivityInterval? {
        let duration = date.timeIntervalSince(previous.date)
        guard source == previous.source, source != .unknown, duration > 0, duration <= 660,
              ticks > previous.ticks,
              abs(Double(ticks - previous.ticks) * Self.tickMS / 1_000 - duration) < 5 else { return nil }
        var apps = [String: AppActivity]()
        for (pid, now) in processes {
            let old = previous.processes[pid]
            let same = old?.start == now.start && old?.name == now.name
            guard same || now.start >= previous.ticks else { continue }
            let cpu = same ? old?.cpu ?? 0 : 0
            let writes = same ? old?.writes ?? 0 : 0
            let wakes = same ? old?.wakes ?? 0 : 0
            guard now.cpu >= cpu, now.writes >= writes, now.wakes >= wakes else { continue }
            let delta = AppActivity(cpuMS: UInt64((Double(now.cpu - cpu) * Self.tickMS).rounded()),
                                    writes: now.writes - writes, wakes: now.wakes - wakes)
            if delta != AppActivity() { apps[now.name, default: AppActivity()].add(delta) }
        }
        return ActivityInterval(start: previous.date, apps: apps)
    }
}
