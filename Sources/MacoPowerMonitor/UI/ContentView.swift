import SwiftUI

@MainActor
final class PanelPreferences: ObservableObject {
    @Published var metrics: Set<ChartMetric> = Set(ChartMetric.allCases)
    @Published var range: ChartTimeRange = .twentyFourHours
}

private typealias Theme = PowerMonitorTheme

struct ContentView: View {
    @ObservedObject var store: PowerMonitorStore
    @ObservedObject var preferences: PanelPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = false
    @State private var analysis = false
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ScrollViewReader { proxy in
            if analysis {
                EnergyReportView(store: store, presented: $analysis)
            } else {
                VStack(spacing: 0) {
                    toolbar(proxy)
                    Divider()
                    if settings {
                        ScrollView {
                            VStack(spacing: 12) { SettingsView(store: store) }.padding(14)
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: 12) {
                                if let error = store.lastErrorMessage ?? store.writeWarning ?? store.historyWarning {
                                    Label(error, systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(Theme.orange).font(.callout)
                                }
                                overview.id("overview")
                                Trends(store: store, preferences: preferences, analysis: $analysis)
                                PowerDetails(store: store)
                            }
                            .padding(14)
                        }
                        .coordinateSpace(name: "dashboard")
                    }
                }
            }
        }
        .frame(width: AppConstants.panelWidth, height: AppConstants.panelHeight)
        .background {
            if !opaque { VisualEffectGlassView(material: .hudWindow, blendingMode: .behindWindow) }
            Theme.backgroundGradient.opacity(opaque ? 1 : 0.93)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.cardBorder))
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
    }

    private func toolbar(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 12) {
            if settings {
                Button { settings = false } label: { Label("返回", systemImage: "chevron.left") }
                    .keyboardShortcut("[")
                Spacer()
                Text("设置").font(.headline)
                Spacer()
                Text("v\(AppConstants.appVersion)").foregroundStyle(Theme.tertiary)
            } else {
                jump("电源监控", "bolt.fill", "overview", proxy).font(.headline)
                if let snapshot = store.latestSnapshot {
                    Text(snapshot.timestamp.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).hour(.twoDigits(amPM: .omitted)).minute().second()))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiary)
                        .help("最近一次采样时间")
                }
                Spacer()
                jump("应用能耗", "square.grid.2x2", "apps", proxy).labelStyle(.iconOnly)
                jump("电池健康", "heart", "health", proxy).labelStyle(.iconOnly)
                Divider().frame(height: 15)
                Button { store.refreshNow() } label: {
                    Label("立即刷新", systemImage: "arrow.clockwise").frame(width: 24, height: 28)
                }
                .labelStyle(.iconOnly).keyboardShortcut("r").disabled(store.refreshing)
                .help("刷新电源数据 (⌘R)")
                Button { settings = true } label: {
                    Label("设置", systemImage: "gearshape").frame(width: 24, height: 28)
                }
                .labelStyle(.iconOnly).keyboardShortcut(",").help("设置 (⌘,)")
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .frame(height: 44)
    }

    private func jump(_ title: String, _ icon: String, _ id: String, _ proxy: ScrollViewProxy) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                proxy.scrollTo(id, anchor: .top)
            }
        } label: {
            Label(title, systemImage: icon).frame(minWidth: 24, minHeight: 28)
        }
        .help(id == "overview" ? "回到顶部" : title)
    }

    private var overview: some View {
        let snapshot = store.latestSnapshot
        let level = snapshot?.batteryLevel ?? 0
        let chargeColor = level < 0.2 && snapshot?.source == .battery ? Theme.orange : Theme.green
        return VStack(spacing: 10) {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 7)
                    Circle().trim(from: 0, to: level)
                        .stroke(chargeColor, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(snapshot.map { PowerFormatting.percent($0.batteryLevel) } ?? "—")
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(width: 72, height: 72).padding(4)
                .accessibilityLabel("电池电量")
                .accessibilityValue(snapshot.map { PowerFormatting.percent($0.batteryLevel) } ?? "未知")
                VStack(alignment: .leading, spacing: 5) {
                    Label(snapshot?.displayStatusText ?? "正在读取", systemImage: snapshot?.source == .acPower ? "powerplug.fill" : "battery.75percent")
                        .font(.headline).foregroundStyle(chargeColor)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(headlinePower.map { String(format: "%.1f", $0) } ?? "—")
                            .font(.system(size: 34, weight: .medium, design: .rounded))
                        Text("W").font(.title3).foregroundStyle(Theme.tertiary)
                        Text(snapshot?.source == .battery ? "电池输出" : "系统输入")
                            .font(.callout).foregroundStyle(Theme.tertiary)
                    }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    Text(estimate).font(.callout).foregroundStyle(Theme.tertiary)
                }
                Spacer(minLength: 0)
            }
            Divider()
            HStack {
                Reading(title: "电池电流", value: PowerFormatting.amps(fromMilliamps: snapshot?.amperageMilliamps))
                Reading(title: "电池电压", value: PowerFormatting.volts(fromMillivolts: snapshot?.voltageMillivolts))
                Reading(title: "适配器额定", value: snapshot?.adapterWatts.map { "\($0) W" } ?? "—")
                    .help("适配器的协商功率上限")
            }
        }
        .padding(14)
        .background(LinearGradient(colors: [chargeColor.opacity(0.105), Theme.accent.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Theme.cardBorder))
    }

    private var headlinePower: Double? {
        guard let snapshot = store.latestSnapshot else { return nil }
        if snapshot.source == .battery { return snapshot.batteryFlowWatts.map { max(0, -$0) } }
        return snapshot.systemPowerWatts
    }

    private var estimate: String {
        guard let snapshot = store.latestSnapshot else { return "等待电源信息" }
        if snapshot.isCharging || snapshot.source == .battery {
            let minutes = snapshot.isCharging ? snapshot.timeToFullChargeMinutes : snapshot.timeToEmptyMinutes
            guard let minutes, minutes > 0 else { return "暂无时间估算" }
            return (snapshot.isCharging ? "距离充满约 " : "预计可用 ") + PowerFormatting.duration(Double(minutes) * 60)
        }
        if let session = store.sessionSummary {
            return "本次连接 " + PowerFormatting.duration(session.elapsed)
        }
        return "暂无会话数据"
    }
}

private struct Trends: View {
    @ObservedObject var store: PowerMonitorStore
    @ObservedObject var preferences: PanelPreferences
    @Binding var analysis: Bool
    @State private var hovered: Int?

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Button { analysis = true } label: {
                    Label("续航分析", systemImage: "chart.bar.xaxis").font(.headline)
                }
                .buttonStyle(.borderless).help("查看掉电时段、应用排行或导出 CSV")
                .disabled(store.loadingHistory)
                Spacer()
                Picker("时间范围", selection: $preferences.range) {
                    ForEach(ChartTimeRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).tint(Color(red: 0.1, green: 0.38, blue: 0.61)).labelsHidden().frame(width: 212)
                .onChange(of: preferences.range) { _ in hovered = nil }
            }
            HStack(spacing: 8) {
                ForEach(ChartMetric.allCases) { metric in
                    let selected = preferences.metrics.contains(metric)
                    Button {
                        if selected {
                            if preferences.metrics.count > 1 { preferences.metrics.remove(metric) }
                        } else { preferences.metrics.insert(metric) }
                        hovered = nil
                    } label: {
                        Label(metric.title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(selected ? Theme.accent : Theme.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 27)
                            .background(selected ? Theme.accent.opacity(0.13) : Theme.sectionBackground, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(selected && preferences.metrics.count == 1 ? "至少保留一项" : "显示或隐藏\(metric.title)趋势")
                }
            }

            if store.loadingHistory {
                ProgressView().controlSize(.small).frame(height: 240)
            } else {
                let metrics = ChartMetric.allCases.filter { preferences.metrics.contains($0) }
                ForEach(metrics) { metric in
                    PowerTrendChart(series: store.chartSeries(for: metric, range: preferences.range), metric: metric,
                                    range: preferences.range, end: store.chartEnd, showsXAxis: metric == metrics.last,
                                    hovered: $hovered)
                }
            }
        }
        .padding(14)
        .background(Theme.sectionBackground, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct Reading: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.tertiary)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct PowerDetails: View {
    @State private var revealSerial = false
    @ObservedObject var store: PowerMonitorStore

    var body: some View {
        let snapshot = store.latestSnapshot
        let session = store.sessionSummary
        VStack(spacing: 12) {
            SectionCard(title: session?.title ?? "当前会话") {
                HStack {
                    Reading(title: "会话时长", value: session.map { PowerFormatting.duration($0.elapsed) } ?? "—")
                    Reading(title: "开始时间", value: session.map { PowerFormatting.clockTime($0.startedAt) } ?? "—")
                    Reading(title: "电量变化", value: session.map { PowerFormatting.signedPercent($0.batteryPercentDelta) } ?? "—")
                }
            }
            SectionCard(title: "电池健康") {
                HStack {
                    Reading(title: store.maximumCapacity == nil ? "容量比" : "最大容量",
                            value: store.maximumCapacity.map { PowerFormatting.plainPercent($0) } ?? PowerFormatting.health(snapshot?.batteryHealthRatio))
                        .help("优先显示系统报告的最大容量，容量比按满充容量与设计容量计算。")
                    Reading(title: "循环次数", value: snapshot?.cycleCount.map(String.init) ?? "—")
                    Reading(title: "电池温度", value: PowerFormatting.temperature(snapshot?.temperatureCelsius))
                }
                Divider()
                HStack {
                    Reading(title: "设计容量", value: PowerFormatting.milliampHours(snapshot?.designCapacity))
                    Reading(title: "满充容量", value: PowerFormatting.milliampHours(snapshot?.fullChargeCapacity))
                    Reading(title: "设计循环", value: snapshot?.designCycleCount.map(String.init) ?? "—")
                }
                HStack {
                    Text("健康状态  \(snapshot?.batteryHealthState ?? "—")")
                    Spacer()
                    if let serial = snapshot?.hardwareSerialNumber {
                        if revealSerial { Text(serial).textSelection(.enabled) }
                        Button(revealSerial ? "隐藏" : "显示序列号") { revealSerial.toggle() }
                            .buttonStyle(.link)
                    } else {
                        Text("序列号  —")
                    }
                }.font(.caption).foregroundStyle(Theme.tertiary)
            }
            .id("health")
            .whenInView { store.loadHealth() }
            SectionCard(title: "应用能耗") {
                HStack {
                    Text(store.scanning ? "测量中…" : store.scanDate.map { PowerFormatting.clockTime($0) } ?? "—")
                        .font(.callout).foregroundStyle(Theme.tertiary)
                    Spacer()
                    Button { store.scanProcesses() } label: {
                        Label("重新测量", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .help("重新测量应用能耗").disabled(store.scanning)
                }
                if let error = store.scanError { Text(error).foregroundStyle(Theme.orange) }
                ForEach(store.topProcesses) { process in
                    HStack {
                        Text(process.command).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(process.primaryScoreText).foregroundStyle(Theme.accent)
                        Text(process.memoryText).foregroundStyle(Theme.tertiary).frame(width: 48, alignment: .trailing)
                    }
                    .font(.callout.monospacedDigit())
                    .help("PID \(process.pid)  ·  CPU \(String(format: "%.1f%%", process.cpuPercent))  ·  内存 \(process.memoryText)")
                }
            }
            .id("apps")
            .whenInView { store.loadProcesses() }
            SectionCard(title: "芯片功耗") {
                HStack {
                    Reading(title: "CPU", value: PowerFormatting.watts(store.subsystem?.cpuWatts))
                    Reading(title: "GPU", value: PowerFormatting.watts(store.subsystem?.gpuWatts))
                    Reading(title: "ANE", value: PowerFormatting.watts(store.subsystem?.aneWatts))
                }
                SubsystemAction(store: store)
            }
            .whenInView { store.loadSubsystem() }
        }
    }
}

private extension View {
    func whenInView(_ action: @escaping () -> Void) -> some View {
        background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named("dashboard"))
                let visible = frame.minY < AppConstants.panelHeight - 64 && frame.maxY > 20
                Color.clear.task(id: visible) {
                    // Initial layout and fast scrolling can briefly expose a section.
                    guard visible else { return }
                    do {
                        try await Task.sleep(for: .milliseconds(350))
                        try Task.checkCancellation()
                        action()
                    } catch { return }
                }
            }
        }
    }
}

private struct SubsystemAction: View {
    @ObservedObject var store: PowerMonitorStore
    var body: some View {
        HStack {
            if let date = store.subsystemDate {
                Text(PowerFormatting.clockTime(date)).font(.callout).foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Button { store.sampleSubsystem() } label: {
                Label(store.samplingSubsystem ? "读取中…" : "授权采样", systemImage: "lock")
            }
            .disabled(store.samplingSubsystem)
        }
        if let error = store.subsystemError { Text(error).font(.caption).foregroundStyle(Theme.orange) }
    }
}

private struct SettingsView: View {
    @ObservedObject var store: PowerMonitorStore
    @ObservedObject private var runtime = AppRuntimeSettings.shared
    @AppStorage(PowermetricsSubsystemPowerProvider.autoAttemptDefaultsKey) private var autoAttempt = false

    private func switchRow(_ title: String, _ symbol: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    var body: some View {
        SectionCard(title: "通用") {
            switchRow("登录时自动启动", "person.crop.circle", isOn: Binding(get: { runtime.launchAtLoginEnabled }, set: { runtime.setLaunchAtLogin(enabled: $0) }))
                .help(runtime.launchAtLoginDetailText)
            if let error = runtime.launchAtLoginErrorMessage {
                Text(error).font(.callout).foregroundStyle(Theme.orange)
            } else if runtime.launchAtLoginStatusText == "待系统批准" {
                Text(runtime.launchAtLoginDetailText).font(.callout).foregroundStyle(Theme.orange)
            }
            Divider()
            switchRow("保持菜单栏常驻", "menubar.rectangle", isOn: Binding(get: { runtime.backgroundKeepAliveEnabled }, set: { runtime.setBackgroundKeepAlive(enabled: $0) }))
                .help("减少系统自动终止应用的机会，允许 Mac 正常睡眠。")
        }
        .onAppear { runtime.refreshLaunchAtLoginStatus() }

        SectionCard(title: "芯片功耗") {
            switchRow("查看时尝试免密 sudo 采样", "cpu", isOn: $autoAttempt)
                .help("仅当芯片功耗区域可见时尝试，需已配置免密 sudo。")
            Divider()
            SubsystemAction(store: store)
            if let metrics = store.subsystem {
                HStack {
                    Reading(title: "CPU", value: PowerFormatting.watts(metrics.cpuWatts))
                    Reading(title: "GPU", value: PowerFormatting.watts(metrics.gpuWatts))
                    Reading(title: "ANE", value: PowerFormatting.watts(metrics.aneWatts))
                }
            }
        }
        SectionCard(title: "历史记录") {
            switchRow("记录应用活动", "chart.bar.xaxis", isOn: Binding(
                get: { store.recordActivity }, set: { store.setActivityRecording($0) }
            ))
            .help("记录应用名称、CPU 用时、写入量和中断唤醒次数。")
            Divider()
            switchRow("保存到本机", "internaldrive", isOn: Binding(
                get: { store.recordHistory }, set: { store.setHistoryRecording($0) }
            ))
            .help("关闭后仅在内存中记录新样本，现有文件保留。")
            Divider()
            HStack {
                Reading(title: "采样间隔", value: "5 分钟")
                Reading(title: "合并写入", value: store.recordHistory ? "30 分钟" : "已关闭")
                Reading(title: "保留时间", value: "10 天")
            }
            .help("切换电源和唤醒时更新，睡眠和正常退出时补存。数据来自 IOPowerSources 与 IOKit。")
        }
        HStack {
            Button("GitHub", action: AppControlActions.openRepository)
            Button("最新版本", action: AppControlActions.openLatestRelease)
            Spacer()
            Button(action: AppControlActions.quitApplication) {
                Label("退出应用", systemImage: "power")
            }.keyboardShortcut("q")
        }.padding(.horizontal, 4)
    }
}
