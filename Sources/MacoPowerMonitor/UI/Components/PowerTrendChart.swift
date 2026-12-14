import SwiftUI

private typealias Theme = PowerMonitorTheme

struct PowerTrendChart: View {
    let series: [PowerChartSeries]
    let metric: ChartMetric
    let range: ChartTimeRange
    let end: Date
    let showsXAxis: Bool
    @Binding var hovered: Int?

    private var start: Date { end.addingTimeInterval(-range.interval) }
    private var step: TimeInterval { range.interval / Double(range.bucketCount) }
    private let margin: CGFloat = 36

    private func label(_ date: Date, detailed: Bool = false) -> String {
        let format = Date.FormatStyle().locale(Locale(identifier: "zh_CN"))
        let time = PowerFormatting.clockTime(date)
        if range == .tenDays {
            let day = date.formatted(format.month(.defaultDigits).day())
            return detailed ? day + " " + time : day
        }
        return time
    }

    private func value(_ line: PowerChartSeries) -> String {
        let index = hovered ?? (range.bucketCount - 1)
        let center = start.addingTimeInterval((Double(index) + 0.5) * step)
        let point = line.points.last { abs($0.timestamp.timeIntervalSince(center)) < step / 2 }
        return point.map { metric.formatValue($0.value) } ?? "—"
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                ForEach(series) { line in
                    HStack(spacing: 4) {
                        Circle().fill(line.id.color).frame(width: 6, height: 6)
                        Text(line.title).foregroundStyle(Theme.tertiary)
                        Text(value(line)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                if let hovered, series.count < 3 && !showsXAxis {
                    Text(label(start.addingTimeInterval((Double(hovered) + 0.5) * step), detailed: true))
                        .foregroundStyle(Theme.accent)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            if series.contains(where: \.hasData) {
                chart
            }
            if showsXAxis {
                HStack {
                    Text(label(start))
                    Spacer()
                    if let hovered {
                        Text(label(start.addingTimeInterval((Double(hovered) + 0.5) * step), detailed: true))
                            .foregroundStyle(Theme.accent)
                    } else {
                        Text(label(start.addingTimeInterval(range.interval / 2)))
                    }
                    Spacer()
                    Text(label(end))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).padding(.leading, margin)
            }
        }
    }

    private var chart: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - margin - 4)
            Canvas { context, size in
                let height = size.height - 14
                let peak = series.flatMap(\.points).map(\.value).max() ?? 0
                let increment = metric == .power ? 10.0 : 0.5
                let maximum = metric == .batteryLevel ? 100 : max(1, ceil(peak / increment)) * increment
                for i in 0...2 {
                    let fraction = Double(i) / 2
                    let y = 7 + height * (1 - fraction)
                    let text = metric.formatValue(fraction * maximum)
                        .replacingOccurrences(of: ".0W", with: "W")
                        .replacingOccurrences(of: ".00A", with: "A")
                    context.draw(Text(text).font(.system(size: 10)).foregroundColor(Theme.muted),
                                 at: CGPoint(x: margin - 5, y: y), anchor: .trailing)
                    var grid = Path()
                    grid.move(to: CGPoint(x: margin, y: y))
                    grid.addLine(to: CGPoint(x: margin + width, y: y))
                    context.stroke(grid, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                if let hovered {
                    let center = margin + (Double(hovered) + 0.5) * width / Double(range.bucketCount)
                    context.fill(Path(CGRect(x: center - 0.5, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.55)))
                }
                for line in series {
                    let color = line.id.color
                    var path = Path()
                    var previous: Date?
                    for point in line.points {
                        let px = margin + width * point.timestamp.timeIntervalSince(start) / range.interval
                        let py = 7 + height * (1 - point.value / maximum)
                        let focused = hovered == Int(point.timestamp.timeIntervalSince(start) / step)
                        if metric == .batteryLevel {
                            let w = min(12, 0.67 * width / Double(range.bucketCount))
                            let rect = CGRect(x: px - w / 2, y: py, width: w, height: max(2, height + 7 - py))
                            context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                         with: .color(focused ? .white : color.opacity(0.85)))
                        } else {
                            let position = CGPoint(x: px, y: py)
                            if let previous, point.timestamp.timeIntervalSince(previous) < step * 1.5 {
                                path.addLine(to: position)
                            } else {
                                path.move(to: position)
                            }
                            previous = point.timestamp
                            let radius: CGFloat = focused ? 4 : (point.id == line.points.last?.id ? 3 : 1.6)
                            context.fill(Path(ellipseIn: CGRect(x: px-radius, y: py-radius, width: radius*2, height: radius*2)),
                                         with: .color(color))
                        }
                    }
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let index = Int(floor((point.x - margin) / width * CGFloat(range.bucketCount)))
                    let next = (0..<range.bucketCount).contains(index) ? index : nil
                    if hovered != next { hovered = next }
                case .ended:
                    hovered = nil
                }
            }
        }
        .frame(height: metric == .batteryLevel ? 52 : 68)
    }
}

private extension PowerChartSeriesKind {
    var color: Color {
        switch self {
        case .systemInputPower: Theme.accent
        case .batteryLevel, .batteryChargePower: Theme.green
        case .batteryDischargePower, .batteryDischargeCurrent: Theme.orange
        case .batteryChargeCurrent: Theme.cyan
        }
    }
}
