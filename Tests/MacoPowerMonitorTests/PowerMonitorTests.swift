import Foundation
import Testing
@testable import MacoPowerMonitor

private func snapshot(_ date: Date, source: PowerSourceKind = .acPower) throws -> PowerSnapshot {
    let data = """
    {"timestamp":\(date.timeIntervalSinceReferenceDate),"source":"\(source.rawValue)",
     "batteryLevel":0.75,"isCharging":false,"isCharged":false,"amperageMilliamps":-240,
     "systemPowerWatts":15.38,"batteryPowerWatts":-2.8,"hardwareSerialNumber":"private"}
    """
    return try JSONDecoder().decode(PowerSnapshot.self, from: Data(data.utf8))
}

private struct Fixture {
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".build/history-\(UUID().uuidString)")
    var store: PowerHistoryStore { PowerHistoryStore(directory: directory) }
    func clean() throws { try FileManager.default.removeItem(at: directory) }
}

@Test func legacyAndPartialWriteRecovery() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let store = fixture.store
    let now = Date()
    #expect(store.load().warning == nil)
    try store.append([HistorySample(snapshot(now.addingTimeInterval(-10)))])
    let file = try #require(FileManager.default.contentsOfDirectory(at: fixture.directory, includingPropertiesForKeys: nil).first)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let old = try encoder.encode([snapshot(now.addingTimeInterval(-700)), snapshot(now.addingTimeInterval(-900_000))])
    let legacy = fixture.directory.appendingPathComponent("power-history.json")
    try old.write(to: legacy)
    let prefix = try Data(contentsOf: file) + Data("{\"partial\"".utf8)
    try prefix.write(to: file)
    try store.append([HistorySample(snapshot(now))])
    let loaded = store.load(now: now)
    #expect(loaded.samples.count == 3)
    #expect(loaded.warning != nil)
    #expect(try Data(contentsOf: file).starts(with: prefix))
    #expect(try Data(contentsOf: legacy) == old)
    #expect(try !String(contentsOf: file, encoding: .utf8).contains("private"))
}

@Test func dayOfBackgroundSampling() async throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let writer = HistoryWriter(store: fixture.store)
    let start = Date().addingTimeInterval(-86_400)
    #expect(AppConstants.refreshInterval >= 300)
    #expect(HistoryWriter.interval >= 1_800)
    let counter = Reports()
    for index in 0..<288 {
        let sample = try HistorySample(snapshot(start.addingTimeInterval(Double(index * 300))))
        writer.enqueue(sample) { message in counter.add(message) }
    }
    #expect(writer.flush() == nil)
    #expect(writer.flush() == nil)
    let reports = await counter.count
    #expect(reports == 47)
    #expect(fixture.store.load().samples.count == 288)
    let files = try FileManager.default.contentsOfDirectory(at: fixture.directory, includingPropertiesForKeys: nil)
    let bytes = try files.reduce(0) { try $0 + Data(contentsOf: $1).count }
    print("24h replay: \(reports + 1) batches, \(bytes) payload bytes")
    #expect(bytes < 65_536)
}

@MainActor private class Reports {
    var count = 0
    func add(_ message: String?) {
        #expect(message == nil)
        count += 1
    }
}

@Test func writeFailureKeepsPendingSamples() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    try Data().write(to: fixture.directory)
    let writer = HistoryWriter(store: fixture.store)
    writer.enqueue(try HistorySample(snapshot(Date()))) { _ in }
    #expect(writer.flush() != nil)
    try fixture.clean()
    #expect(writer.flush() == nil)
    #expect(fixture.store.load().samples.count == 1)
}

@Test func prunesOnlyExpiredDailyFiles() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let now = Date()
    try fixture.store.append([HistorySample(snapshot(now)), HistorySample(snapshot(now.addingTimeInterval(-12 * 86_400)))])
    let other = fixture.directory.appendingPathComponent("trend-backup.jsonl")
    try Data().write(to: other)
    try fixture.store.prune(now: now)
    #expect(FileManager.default.fileExists(atPath: other.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path).count == 2)
    #expect(fixture.store.load().samples.count == 1)
}

@Test @MainActor func refreshCoalescingAndSourceBoundaries() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let store = PowerMonitorStore(historyStore: fixture.store)
    let start = Date().addingTimeInterval(-300)
    for offset in 0..<50 {
        store.apply(try snapshot(start.addingTimeInterval(Double(offset))))
    }
    store.apply(try snapshot(start.addingTimeInterval(51), source: .battery))
    store.apply(try snapshot(start.addingTimeInterval(52)))
    store.apply(try snapshot(start.addingTimeInterval(200)))
    #expect(store.sessionSummary?.elapsed == 148)
    #expect(store.chartSeries(for: .chargeRate, range: .oneHour).first?.latestValue == 0.24)
    #expect(store.chartSeries(for: .batteryLevel, range: .tenDays).first?.latestValue == 75)
    #expect(fixture.store.load().samples.isEmpty)
    store.suspend()
    #expect(fixture.store.load().samples.count == 4)
}

@Test func processNamesAndMissingMetrics() {
    let row = ProcessEnergyStatsProvider.parseRow("245 App Helper (Rende 26.2 454M+ 28.0")
    #expect(row?.command == "App Helper (Rende")
    #expect(row?.powerScore == 28)
    let metrics = SupplementalBatteryMetricsProvider.metrics(from: ["AdapterDetails": ["Watts": 65]])
    #expect(metrics.systemInputWatts == nil)
    #expect(metrics.adapterWatts == 65)
}

@Test @MainActor func memoryOnlyMode() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let suite = "history-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = PowerMonitorStore(historyStore: fixture.store, defaults: defaults)
    let date = Date()
    store.apply(try snapshot(date.addingTimeInterval(-3_600)))
    store.setHistoryRecording(false)
    store.apply(try snapshot(date, source: .battery))
    store.suspend()
    #expect(fixture.store.load().samples.count == 1)
    #expect(store.latestSnapshot?.source == .battery)
    #expect(store.chartSeries(for: .batteryLevel, range: .oneHour).first?.latestValue == 75)
    #expect(!PowerMonitorStore(historyStore: fixture.store, defaults: defaults).recordHistory)
}

@Test func activityCountersHandlePIDReuseSleepAndSwitches() throws {
    typealias Baseline = ActivityBaseline
    let start = Date()
    let second = UInt64(1_000 / Baseline.tickMS)
    let before = Baseline(date: start, source: .battery, ticks: second * 100, processes: [
        12: .init(start: 8, name: "Editor", cpu: second, writes: 200, wakes: 8),
        13: .init(start: 9, name: "Old", cpu: 40, writes: 20, wakes: 4)
    ])
    let after = Baseline(date: start.addingTimeInterval(300), source: .battery, ticks: second * 400, processes: [
        12: .init(start: 8, name: "Editor", cpu: second * 4, writes: 300, wakes: 38),
        13: .init(start: second * 150, name: "New", cpu: second, writes: 60, wakes: 5),
        14: .init(start: second * 152, name: "Editor", cpu: second, writes: 15, wakes: 4),
        15: .init(start: 12, name: "No baseline", cpu: second, writes: 10000, wakes: 10)
    ])
    let interval = try #require(after.interval(since: before))
    #expect(interval.apps == [
        "New": AppActivity(cpuMS: 1000, writes: 60, wakes: 5),
        "Editor": AppActivity(cpuMS: 4000, writes: 115, wakes: 34)
    ])
    #expect(try ActivityInterval.unpack(interval.packed()).apps == interval.apps)
    #expect(Baseline.appName(path: "/Applications/Editor.app/Contents/Helpers/Child.app/Contents/MacOS/Child") == "Editor")
    let slept = Baseline(date: after.date, source: .battery, ticks: after.ticks - 30 * second, processes: after.processes)
    let ac = Baseline(date: after.date, source: .acPower, ticks: after.ticks, processes: after.processes)
    #expect(slept.interval(since: before) == nil)
    #expect(ac.interval(since: before) == nil)
}

@Test func analysisAndCSVReadPersistedAppIntervals() throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let now = Date()
    let start = now.addingTimeInterval(-300)
    let interval = ActivityInterval(start: start, apps: [
        "Editor": AppActivity(cpuMS: 150_000, writes: 103, wakes: 200),
        "=other,app": AppActivity(cpuMS: 30_000, writes: 800, wakes: 10)
    ])
    try fixture.store.append([
        HistorySample(snapshot(start.addingTimeInterval(-400), source: .battery)),
        HistorySample(snapshot(start, source: .battery), segmentStart: true),
        HistorySample(snapshot(now, source: .battery), activity: interval.packed())
    ])
    let query = EnergyReport.Query(end: now)
    let rows = fixture.store.load(now: now).samples
    let report = try EnergyReport.build(rows, query: query)
    #expect(report.total.seconds == 300)
    #expect(report.coveredSeconds == 300)
    #expect(report.total.average == 2.8)
    #expect(report.ranked(by: .cpu).first?.key == "Editor")
    #expect(report.ranked(by: .writes).first?.key == "=other,app")
    #expect(report.ranked(by: .wakes).first?.key == "Editor")
    #expect(try EnergyReport.build(rows, query: .init(source: .acPower, end: now)).apps.isEmpty)
    let output = fixture.directory.appendingPathComponent("report.csv")
    try EnergyReport.export(rows, query: query, to: output)
    let csv = try String(contentsOf: output, encoding: .utf8)
    #expect(csv.contains("\"\u{27}=other,app\",30000,800,10"))
    #expect(csv.contains("\"Editor\",150000,103,200"))
    #expect(csv.split(whereSeparator: \.isNewline).count == 6)
}

@Test func oldSamplingGapsAndDrainRate() throws {
    let end = Date()
    let samples = try [(-1200.0, 1.0), (-600, 0.9), (-300, 0.8), (0, 0.75)].map { offset, level in
        let json = """
        {"timestamp":\(end.addingTimeInterval(offset).timeIntervalSinceReferenceDate),"source":"battery","batteryLevel":\(level)}
        """
        return try JSONDecoder().decode(HistorySample.self, from: Data(json.utf8))
    }
    let legacy = try EnergyReport.build(samples, query: .init(end: end))
    #expect(legacy.total.seconds == 0)
    #expect(legacy.total.drainPerHour == nil)
    let modern = try samples.map { item in
        let json = """
        {"timestamp":\(item.timestamp.timeIntervalSinceReferenceDate),"source":"battery","batteryLevel":\(item.batteryLevel),"segmentStart":false}
        """
        return try JSONDecoder().decode(HistorySample.self, from: Data(json.utf8))
    }
    let report = try EnergyReport.build(modern, query: .init(end: end))
    #expect(report.total.seconds == 1200)
    #expect(report.total.drainPerHour?.rounded() == 75)
    #expect(report.coveredSeconds == 0)
}

@Test @MainActor func suspendStopsCollectionAndBreaksHistory() async throws {
    let fixture = Fixture()
    defer { try? fixture.clean() }
    let store = PowerMonitorStore(historyStore: fixture.store)
    let end = Date()
    store.apply(try snapshot(end.addingTimeInterval(-150), source: .battery))
    store.suspend()
    store.refreshNow()
    #expect(!store.refreshing)
    store.apply(try snapshot(end, source: .battery))
    store.suspend()
    let report = try EnergyReport.build(fixture.store.load().samples, query: .init(end: end))
    #expect(report.total.seconds == 0)
}
