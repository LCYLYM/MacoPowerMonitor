import Foundation

// The optional compressed activity payload stays packed until the user requests analysis.
struct HistorySample: Codable, Equatable, Sendable {
    let timestamp: Date
    let source: PowerSourceKind
    let batteryLevel: Double
    let amperageMilliamps: Int?
    let systemPowerWatts: Double?
    let batteryPowerWatts: Double?
    let activity: Data?
    let segmentStart: Bool?

    init(_ snapshot: PowerSnapshot, activity: Data? = nil, segmentStart: Bool = false) {
        self.segmentStart = segmentStart
        self.activity = activity
        timestamp = snapshot.timestamp
        source = snapshot.source
        batteryLevel = snapshot.batteryLevel
        amperageMilliamps = snapshot.amperageMilliamps
        systemPowerWatts = snapshot.systemPowerWatts
        batteryPowerWatts = snapshot.batteryFlowWatts
    }
}

struct HistoryLoad: Sendable {
    var samples: [HistorySample] = []
    var warning: String?
}

struct PowerHistoryStore: Sendable {
    static let retention: TimeInterval = 10 * 86_400
    static let limit = 30_000
    private let directory: URL

    init(directory: URL = AppPaths.applicationSupportDirectory) {
        self.directory = directory
    }

    private func day(_ date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / 86_400))
    }

    private func file(_ index: Int) -> URL {
        directory.appendingPathComponent("trend-\(index).jsonl")
    }

    func load(now: Date = Date()) -> HistoryLoad {
        var result = HistoryLoad()
        let cutoff = now.addingTimeInterval(-Self.retention)
        let legacy = directory.appendingPathComponent("power-history.json")
        let decoder = JSONDecoder()
        do {
            let modified = try legacy.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if (modified ?? .distantFuture) >= cutoff {
                decoder.dateDecodingStrategy = .iso8601
                result.samples = try decoder.decode([HistorySample].self, from: Data(contentsOf: legacy))
            }
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            result.warning = "旧版历史读取失败，原文件已保留。"
        }

        decoder.dateDecodingStrategy = .deferredToDate
        for index in day(cutoff)...day(now) {
            do {
                let data = try Data(contentsOf: file(index))
                for line in data.split(separator: 10) {
                    if let sample = try? decoder.decode(HistorySample.self, from: Data(line)) {
                        result.samples.append(sample)
                    } else {
                        result.warning = "已跳过损坏的历史记录。"
                    }
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                result.warning = "部分历史记录无法读取。"
            }
        }
        result.samples.removeAll { $0.timestamp < cutoff || $0.timestamp > now }
        result.samples.sort { $0.timestamp < $1.timestamp }
        var last: Date?
        result.samples = result.samples.suffix(Self.limit).filter { sample in
            defer { last = sample.timestamp }
            return last != sample.timestamp
        }
        return result
    }

    func append(_ batch: [HistorySample]) throws {
        guard !batch.isEmpty else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        for (index, samples) in Dictionary(grouping: batch, by: { day($0.timestamp) }) {
            var data = Data()
            for sample in samples {
                // A new batch stays readable even if the last write ended mid-line.
                data.append(10)
                data.append(try encoder.encode(sample))
            }
            data.append(10)
            let url = file(index)
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url, options: .withoutOverwriting)
            } else {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        }
    }

    func prune(now: Date) throws {
        let oldest = day(now.addingTimeInterval(-Self.retention))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        for name in names where name.hasPrefix("trend-") && name.hasSuffix(".jsonl") {
            guard let index = Int(name.dropFirst(6).dropLast(6)), index < oldest,
                  name == file(index).lastPathComponent else { continue }
            try FileManager.default.removeItem(at: file(index))
        }
    }
}

// The serial queue owns the buffer, including during a synchronous sleep/quit drain.
final class HistoryWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.codex.MacoPowerMonitor.history", qos: .utility)
    private let store: PowerHistoryStore
    private var pending: [HistorySample] = []
    private var lastAttempt: Date?
    private var lastPrune: Date?
    static let interval: TimeInterval = 1_800

    init(store: PowerHistoryStore) { self.store = store }

    func enqueue(_ sample: HistorySample, report: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async { [self] in
            pending.append(sample)
            if pending.count > PowerHistoryStore.limit { pending.removeFirst(pending.count - PowerHistoryStore.limit) }
            let delta = sample.timestamp.timeIntervalSince(lastAttempt ?? pending[0].timestamp)
            guard delta >= Self.interval || delta < 0 else { return }
            let message = write(now: sample.timestamp)
            DispatchQueue.main.async { report(message) }
        }
    }

    func flush() -> String? {
        queue.sync { write(now: Date()) }
    }

    private func write(now: Date) -> String? {
        guard !pending.isEmpty else { return nil }
        lastAttempt = now
        do {
            try store.append(pending)
            pending.removeAll(keepingCapacity: true)
            if !Calendar.current.isDate(lastPrune ?? .distantPast, inSameDayAs: now) {
                try store.prune(now: now)
                lastPrune = now
            }
            return nil
        } catch {
            return "历史存储失败：\(error.localizedDescription)"
        }
    }
}
