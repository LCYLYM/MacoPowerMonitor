import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EnergyReportView: View {
    @ObservedObject var store: PowerMonitorStore
    @Binding var presented: Bool
    @State private var source = PowerSourceKind.battery
    @State private var range = ChartTimeRange.twentyFourHours
    @State private var hour: Date?
    @State private var metric = ActivityMetric.cpu
    @State private var report: EnergyReport?
    @State private var exporting = false
    @State private var message: String?
    @State private var expanded = false
    private typealias Theme = PowerMonitorTheme

    private var query: EnergyReport.Query {
        EnergyReport.Query(source: source, range: range, hour: hour, end: store.chartEnd)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { presented = false } label: { Label("返回", systemImage: "chevron.left") }
                    .keyboardShortcut("[")
                Spacer()
                Text("续航分析").font(.headline)
                Spacer()
                Button(action: export) {
                    Label("导出 CSV", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                        .frame(width: 40, height: 28)
                }
                .help("导出所选时间段的电源和应用记录（CSV）")
                .disabled(exporting || report == nil)
            }
            .buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 44)
            Divider()
            HStack {
                Picker("供电", selection: $source) {
                    Text("电池").tag(PowerSourceKind.battery)
                    Text("外接").tag(PowerSourceKind.acPower)
                }.frame(width: 118)
                Spacer()
                Picker("时间范围", selection: $range) {
                    ForEach(ChartTimeRange.allCases) { Text($0.title).tag($0) }
                }
            }
            .pickerStyle(.segmented).labelsHidden().padding(14)
            .tint(Color(red: 0.1, green: 0.38, blue: 0.61))
            .onChange(of: source) { _ in hour = nil }
            .onChange(of: range) { _ in hour = nil }

            ScrollView {
                VStack(spacing: 12) {
                    if let hour {
                        Button { self.hour = nil } label: {
                            Label(hourLabel(hour), systemImage: "xmark.circle.fill")
                        }.help("回到全部时段")
                    }
                    if let message { Text(message).font(.callout).textSelection(.enabled) }
                    if let warning = store.activityWarning { Text(warning).foregroundStyle(Theme.orange) }
                    if let report {
                        if report.total.seconds > 0 {
                            summary(report.total)
                        } else if report.coveredSeconds == 0 {
                            Label(source == .battery ? "暂无电池供电记录" : "暂无外接电源记录", systemImage: "clock")
                                .foregroundStyle(Theme.tertiary).padding(.vertical, 32)
                        }
                        if report.damaged > 0 {
                            Text("跳过 \(report.damaged) 条损坏记录").foregroundStyle(Theme.orange)
                        }
                        if report.total.seconds > 0 || report.coveredSeconds > 0 {
                            ranking(report)
                            if hour == nil && !report.periods.isEmpty { periods(report.periods) }
                        }
                    } else {
                        ProgressView().controlSize(.small).padding()
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 14)
            }
            .id(hour)
            .id(source)
            .id(range)
        }
        .task(id: query) {
            report = nil
            expanded = false
            message = nil
            let data = store.history
            let selection = query
            let task = Task.detached(priority: .userInitiated) { try EnergyReport.build(data, query: selection) }
            do {
                let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                if !Task.isCancelled { report = result }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func summary(_ period: PowerPeriod) -> some View {
        HStack {
            Reading(title: "采样时长", value: PowerFormatting.duration(period.seconds))
            if source == .battery, hour == nil, let rate = period.drainPerHour {
                Reading(title: "每小时掉电", value: String(format: "%.1f%%", rate))
                    .help("按有效电池供电时长计算平均每小时电量降幅")
            } else {
                Reading(title: "电量变化", value: PowerFormatting.signedPercent(period.delta))
            }
            Reading(title: source == .battery ? "平均放电" : "平均输入", value: PowerFormatting.watts(period.average))
                .help("按有效功率样本的时长加权平均")
        }
        .padding(14)
        .background(Theme.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
    }

    private func ranking(_ report: EnergyReport) -> some View {
        let rows = report.ranked(by: metric)
        let peak = Double(rows.first.map { metric.value($0.value) } ?? 1)
        return VStack(spacing: 10) {
            HStack {
                Text("应用活动").font(.headline)
                Spacer()
                if report.coveredSeconds > 0 {
                    Text("已记录 " + PowerFormatting.duration(report.coveredSeconds))
                        .font(.caption).foregroundStyle(Theme.tertiary)
                }
            }
            if report.coveredSeconds == 0 {
                Text(store.recordActivity ? "暂无应用记录 · 每 5 分钟统计一次" : "应用记录已关闭")
                    .font(.callout).foregroundStyle(Theme.tertiary).padding(.vertical, 6)
            } else {
                Picker("排序", selection: $metric) {
                    ForEach(ActivityMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().tint(Color(red: 0.1, green: 0.38, blue: 0.61))
                .help(metric.hint)
                if rows.isEmpty { Text("该时段未记录到\(metric.rawValue)活动").foregroundStyle(Theme.tertiary) }
                LazyVStack(spacing: 6) {
                    ForEach(rows.prefix(expanded ? rows.count : 5), id: \.key) { row in
                        HStack {
                            Text(verbatim: row.key).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(metric.format(row.value, seconds: report.coveredSeconds))
                                .monospacedDigit().foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, 8).frame(height: 26)
                        .background {
                            GeometryReader { proxy in
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Theme.accent.opacity(0.12))
                                    .frame(width: proxy.size.width * Double(metric.value(row.value)) / peak)
                            }
                        }
                        .help(row.key + " · " + metric.hint)
                    }
                }
                if rows.count > 5 {
                    Button(expanded ? "收起" : "查看全部 \(rows.count) 项") { expanded.toggle() }
                        .buttonStyle(.link)
                }
            }
        }
        .padding(12).background(Theme.sectionBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private func hourLabel(_ date: Date) -> String {
        date.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month(.defaultDigits).day())
            + " " + PowerFormatting.clockTime(date)
    }

    private func periods(_ periods: [PowerPeriod]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(source == .battery ? "按掉电量排序" : "按平均输入排序").font(.headline)
            LazyVStack(spacing: 0) {
                ForEach(periods) { period in
                    Button { hour = period.id } label: {
                        HStack {
                            Text(hourLabel(period.id))
                            Spacer()
                            Text(PowerFormatting.duration(period.seconds)).foregroundStyle(Theme.tertiary)
                            Text(PowerFormatting.signedPercent(period.delta)).frame(width: 50, alignment: .trailing)
                            Text(PowerFormatting.watts(period.average)).frame(width: 68, alignment: .trailing)
                            Image(systemName: "chevron.right").foregroundStyle(Theme.tertiary)
                        }
                        .font(.callout.monospacedDigit()).frame(height: 32).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("查看该小时记录的应用活动")
                    Divider()
                }
            }
        }.padding(12).background(Theme.sectionBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "MacoPower-\(source.rawValue).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let samples = store.history
        let selection = query
        exporting = true
        message = "正在导出…"
        Task {
            defer { exporting = false }
            do {
                try await Task.detached(priority: .utility) {
                    try EnergyReport.export(samples, query: selection, to: url)
                }.value
                message = "已保存 \(url.lastPathComponent)"
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
