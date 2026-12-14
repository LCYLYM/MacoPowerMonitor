import Foundation
import OSLog

@MainActor
final class PowerMonitorStore: ObservableObject {
    static let shared = PowerMonitorStore()
    @Published private(set) var latestSnapshot: PowerSnapshot?
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var historyWarning: String?
    @Published private(set) var writeWarning: String?
    @Published private(set) var refreshing = false
    @Published private(set) var loadingHistory = false
    @Published private(set) var topProcesses: [ProcessEnergyStat] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanDate: Date?
    @Published private(set) var scanError: String?
    @Published private(set) var maximumCapacity: Double?
    @Published private(set) var subsystem: SubsystemPowerMetrics?
    @Published private(set) var subsystemDate: Date?
    @Published private(set) var samplingSubsystem = false
    @Published private(set) var subsystemError: String?

    @Published private(set) var recordHistory: Bool
    private let defaults: UserDefaults
    private static let recordHistoryKey = "history.saveToDisk"
    private let collector: PowerSnapshotCollecting
    private let historyStore: PowerHistoryStore
    private let writer: HistoryWriter
    private let scheduler = RepeatingTaskScheduler(interval: AppConstants.refreshInterval, tolerance: AppConstants.refreshTolerance)
    private let logger = Logger(subsystem: AppConstants.subsystem, category: "store")
    private var loadedHistory = false
    private(set) var history: [HistorySample] = []
    private var baseline: ActivityBaseline?
    private var baselineGeneration = 0
    @Published private(set) var activityWarning: String?
    @Published private(set) var recordActivity: Bool
    private static let activityKey = "history.appActivity"
    private var cachedBuckets: (range: ChartTimeRange, buckets: [Bucket])?
    private var lastHealthCheck: Date?
    private var lastAutoAttempt: Date?
    private var refreshPending = false
    private var sleeping = false
    private var segmentStart = true
    private var generation = 0
    private typealias Bucket = (timestamp: Date, snapshots: [HistorySample])

    init(collector: PowerSnapshotCollecting = SystemPowerSnapshotCollector(), historyStore: PowerHistoryStore = PowerHistoryStore(),
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recordActivity = defaults.object(forKey: Self.activityKey) as? Bool ?? true
        self.recordHistory = defaults.object(forKey: Self.recordHistoryKey) as? Bool ?? true
        self.collector = collector
        self.historyStore = historyStore
        self.writer = HistoryWriter(store: historyStore)
    }

    func setHistoryRecording(_ enabled: Bool) {
        guard enabled != recordHistory else { return }
        if !enabled { writeWarning = writer.flush() }
        resetActivity()
        recordHistory = enabled
        defaults.set(enabled, forKey: Self.recordHistoryKey)
    }

    private func resetActivity() {
        baseline = nil
        baselineGeneration += 1
    }

    func setActivityRecording(_ enabled: Bool) {
        resetActivity()
        recordActivity = enabled
        activityWarning = nil
        defaults.set(enabled, forKey: Self.activityKey)
    }

    func start() {
        sleeping = false
        scheduler.start { [weak self] in
            Task { @MainActor in self?.refreshNow() }
        }
        refreshNow()
    }

    func suspend() {
        sleeping = true
        segmentStart = true
        resetActivity()
        generation += 1
        scheduler.stop()
        if let message = writer.flush() {
            writeWarning = message
            logger.error("\(message, privacy: .private)")
        }
    }

    func openPanel() {
        if let latestSnapshot, Date().timeIntervalSince(latestSnapshot.timestamp) > 10 {
            refreshNow()
        } else if latestSnapshot == nil && !refreshing {
            refreshNow()
        }
        guard !loadedHistory else { return }
        loadedHistory = true
        loadingHistory = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { [historyStore] in
                historyStore.load()
            }.value
            if let first = history.first {
                history = loaded.samples.prefix { $0.timestamp < first.timestamp } + history
            } else {
                history = loaded.samples
            }
            cachedBuckets = nil
            historyWarning = loaded.warning
            loadingHistory = false
        }
    }

    func loadHealth() {
        guard !sleeping else { return }
        if Date().timeIntervalSince(lastHealthCheck ?? .distantPast) >= 86_400 {
            lastHealthCheck = Date()
            Task {
                maximumCapacity = await Task.detached(priority: .utility) {
                    try? SupplementalBatteryMetricsProvider.maximumCapacity()
                }.value
            }
        }
    }

    func loadProcesses() {
        guard !sleeping else { return }
        if Date().timeIntervalSince(scanDate ?? .distantPast) >= 300 && scanError == nil {
            scanProcesses()
        }
    }

    func loadSubsystem() {
        guard !sleeping else { return }
        if UserDefaults.standard.bool(forKey: PowermetricsSubsystemPowerProvider.autoAttemptDefaultsKey),
           Date().timeIntervalSince(lastAutoAttempt ?? .distantPast) >= 600 {
            lastAutoAttempt = Date()
            sampleSubsystem(interactive: false)
        }
    }

    func scanProcesses() {
        guard !sleeping else { return }
        guard !scanning else { return }
        scanning = true
        scanError = nil
        Task {
            defer { scanning = false }
            do {
                topProcesses = try await Task.detached(priority: .utility) {
                    try ProcessEnergyStatsProvider.currentStats()
                }.value
                scanDate = Date()
                if topProcesses.isEmpty { scanError = "未读到进程数据，请重试。" }
            } catch {
                scanError = error.localizedDescription
            }
        }
    }

    func sampleSubsystem(interactive: Bool = true) {
        guard !sleeping else { return }
        guard !samplingSubsystem else { return }
        samplingSubsystem = true
        subsystemError = nil
        Task {
            defer { samplingSubsystem = false }
            do {
                subsystem = try await Task.detached(priority: .utility) {
                    let provider = PowermetricsSubsystemPowerProvider.shared
                    return try interactive ? provider.refreshInteractively() : provider.fetchMetrics()
                }.value
                subsystemDate = Date()
            } catch {
                subsystemError = interactive ? error.localizedDescription : "自动读取失败，可手动授权采样。"
            }
        }
    }

    func refreshNow() {
        guard !sleeping else { return }
        guard !refreshing else {
            refreshPending = true
            return
        }
        refreshing = true
        let current = generation
        Task {
            defer {
                refreshing = false
                if refreshPending {
                    refreshPending = false
                    refreshNow()
                }
            }
            do {
                let snapshot = try await Task.detached(priority: .utility) { [collector] in
                    try collector.readSnapshot()
                }.value
                guard generation == current else { return }
                lastErrorMessage = nil
                if baseline?.source != snapshot.source { resetActivity() }
                let elapsed = snapshot.timestamp.timeIntervalSince(baseline?.date ?? .distantPast)
                var payload: Data?
                if recordActivity && (elapsed >= AppConstants.refreshInterval - AppConstants.refreshTolerance || elapsed < 0) {
                    let revision = baselineGeneration
                    do {
                        let result = try await Task.detached(priority: .utility) { [baseline] in
                            let next = try ActivityBaseline.capture(at: snapshot.timestamp, source: snapshot.source, previous: baseline)
                            let activity = baseline.flatMap { next.interval(since: $0) }
                            return (next, try activity?.packed())
                        }.value
                        if revision == baselineGeneration {
                            baseline = result.0
                            payload = result.1
                            activityWarning = nil
                        }
                    } catch {
                        activityWarning = "无法读取应用活动，电源采样继续。"
                    }
                }
                guard generation == current else { return }
                apply(snapshot, activity: payload)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    func apply(_ snapshot: PowerSnapshot, activity: Data? = nil) {
        latestSnapshot = snapshot
        let sample = HistorySample(snapshot, activity: activity, segmentStart: segmentStart)
        if !segmentStart, activity == nil, let last = history.last, last.source == sample.source,
           (0..<60).contains(sample.timestamp.timeIntervalSince(last.timestamp)) { return }
        let cutoff = snapshot.timestamp.addingTimeInterval(-PowerHistoryStore.retention)
        if let last = history.last, last.timestamp > snapshot.timestamp {
            history.removeAll { $0.timestamp > snapshot.timestamp }
        }
        segmentStart = false
        history.append(sample)
        let expired = history.prefix { $0.timestamp < cutoff }.count
        let excess = max(expired, history.count - PowerHistoryStore.limit)
        if excess > 0 { history.removeFirst(excess) }
        cachedBuckets = nil
        guard recordHistory else { return }
        writer.enqueue(sample) { [weak self] message in self?.writeWarning = message }
    }

    var chartEnd: Date { history.last?.timestamp ?? .distantPast }

    func chartSeries(for metric: ChartMetric, range: ChartTimeRange) -> [PowerChartSeries] {
        let buckets = chartBuckets(for: range)
        guard !buckets.isEmpty else {
            return []
        }

        switch metric {
        case .power:
            return [
                buildSeries(kind: .systemInputPower, buckets: buckets) { bucket in
                    average(bucket.compactMap(\.systemPowerWatts).filter { $0 > 0.05 })
                },
                buildSeries(kind: .batteryDischargePower, buckets: buckets) { bucket in
                    average(bucket.compactMap(\.batteryPowerWatts).filter { $0 < -0.05 }.map(abs))
                },
                buildSeries(kind: .batteryChargePower, buckets: buckets) { bucket in
                    average(bucket.compactMap(\.batteryPowerWatts).filter { $0 > 0.05 })
                },
            ]
        case .batteryLevel:
            return [
                buildSeries(kind: .batteryLevel, buckets: buckets) { bucket in
                    average(bucket.map { $0.batteryLevel * 100.0 })
                },
            ]
        case .chargeRate:
            return [
                buildSeries(kind: .batteryDischargeCurrent, buckets: buckets) { bucket in
                    average(bucket.compactMap(\.amperageMilliamps).filter { $0 < 0 }.map { abs(Double($0)) / 1_000.0 })
                },
                buildSeries(kind: .batteryChargeCurrent, buckets: buckets) { bucket in
                    average(bucket.compactMap(\.amperageMilliamps).filter { $0 > 0 }.map { Double($0) / 1_000.0 })
                },
            ]
        }
    }

    private func chartBuckets(for range: ChartTimeRange) -> [Bucket] {
        if let cachedBuckets, cachedBuckets.range == range { return cachedBuckets.buckets }
        let lowerBound = chartEnd.addingTimeInterval(-range.interval)
        let samples = history.reversed().prefix { $0.timestamp >= lowerBound }

        guard !samples.isEmpty else {
            return []
        }

        let bucketWidth = range.interval / Double(range.bucketCount)
        var buckets: [[HistorySample]] = Array(repeating: [], count: range.bucketCount)

        for sample in samples {
            let elapsed = sample.timestamp.timeIntervalSince(lowerBound)
            let index = min(max(Int(elapsed / bucketWidth), 0), range.bucketCount - 1)
            buckets[index].append(sample)
        }

        let result: [Bucket] = buckets.enumerated().compactMap { index, bucket in
            guard !bucket.isEmpty else { return nil }

            let timestamp = lowerBound.addingTimeInterval((Double(index) + 0.5) * bucketWidth)
            return (
                timestamp: timestamp,
                snapshots: bucket
            )
        }
        cachedBuckets = (range, result)
        return result
    }

    private func buildSeries(
        kind: PowerChartSeriesKind,
        buckets: [Bucket],
        valueForBucket: ([HistorySample]) -> Double?
    ) -> PowerChartSeries {
        let points = buckets.compactMap { bucket -> PowerChartPoint? in
            guard let value = valueForBucket(bucket.snapshots) else {
                return nil
            }

            return PowerChartPoint(timestamp: bucket.timestamp, value: value)
        }

        return PowerChartSeries(id: kind, points: points)
    }

    private func average(_ values: [Double]) -> Double? {
        guard !values.isEmpty else {
            return nil
        }

        return values.reduce(0, +) / Double(values.count)
    }

    var sessionSummary: SessionSummary? {
        guard let latestSnapshot else {
            return nil
        }

        guard var earliest = history.last else { return nil }
        for sample in history.reversed().dropFirst() {
            guard sample.source == earliest.source, earliest.segmentStart != true,
                  earliest.timestamp.timeIntervalSince(sample.timestamp) <= (earliest.segmentStart == nil ? 90 : 660) else { break }
            earliest = sample
        }

        let deltaPercent = (latestSnapshot.batteryLevel - earliest.batteryLevel) * 100.0
        let title: String
        switch latestSnapshot.source {
        case .battery:
            title = "自断开电源起"
        case .acPower where latestSnapshot.isCharging:
            title = "自接通电源起"
        case .acPower:
            title = "当前外接电源会话"
        case .unknown:
            title = "当前采样会话"
        }

        return SessionSummary(
            title: title,
            startedAt: earliest.timestamp,
            elapsed: latestSnapshot.timestamp.timeIntervalSince(earliest.timestamp),
            batteryPercentDelta: deltaPercent,
            capacityDeltaMah: nil
        )
    }
}
