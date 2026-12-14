import Charts
import SwiftUI
import TypeTraceKit

struct WorkloadData {
    var totals = Store.Totals()
    var previous = Store.Totals()
    var series: [SeriesPoint] = []
    var hours: [Bucket] = []
    var bounds: [DayBounds] = []
    var sessions: [SessionSummary] = []
    var breaks = BreakSummary()
    var categories: [CategoryShare] = []
    var stamina: [StaminaBand] = []

    struct CategoryShare: Identifiable {
        var category: AppCategory
        var chars: Int
        var activeMs: Int
        var id: String { category.rawValue }
    }

    /// Speed and correction rate for sessions of a given length.
    struct StaminaBand: Identifiable {
        var label: String
        var sessions: Int
        var speed: Int
        var correctionRate: Double
        var id: String { label }
    }

    var typicalStart: Int? { median(bounds.map(\.firstSecond)) }
    var typicalEnd: Int? { median(bounds.map(\.lastSecond)) }
    var longestSession: TimeInterval { sessions.map(\.duration).max() ?? 0 }

    /// Share of characters typed in sessions of five minutes or more.
    var focusShare: Double {
        let total = sessions.reduce(0) { $0 + $1.chars }
        guard total > 0 else { return 0 }
        return Double(sessions.filter { $0.duration >= 300 }.reduce(0) { $0 + $1.chars }) / Double(total)
    }

    /// Typing sessions started per active hour: how often work is picked up again.
    var sessionsPerHour: Double {
        totals.activeMs > 60_000 ? Double(sessions.count) / (Double(totals.activeMs) / 3_600_000) : 0
    }

    func share(outsideHours start: Int, _ end: Int) -> Double {
        let total = hours.reduce(0) { $0 + $1.chars.total }
        guard total > 0 else { return 0 }
        let outside = hours.filter { $0.index < start || $0.index >= end }.reduce(0) { $0 + $1.chars.total }
        return Double(outside) / Double(total)
    }

    var weekendShare: Double {
        let total = bounds.reduce(0) { $0 + $1.activeMs }
        guard total > 0 else { return 0 }
        return Double(bounds.filter { $0.weekday == 0 || $0.weekday == 6 }.reduce(0) { $0 + $1.activeMs }) / Double(total)
    }

    private func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    static func load(_ store: Store, range: TimeRange) -> WorkloadData {
        var data = WorkloadData()
        data.totals = (try? store.totals(from: range.from, to: range.to)) ?? .init()
        data.previous = (try? store.totals(from: range.previous.from, to: range.previous.to)) ?? .init()
        data.series = Series.load(store, range: range)
        let sparse = (try? store.hoursOfDay(from: range.from, to: range.to)) ?? []
        data.hours = (0..<24).map { hour in sparse.first { $0.index == hour } ?? Bucket(index: hour) }
        data.bounds = (try? store.dayBounds(from: range.from, to: range.to)) ?? []
        data.sessions = (try? store.sessions(from: range.from, to: range.to)) ?? []
        data.breaks = Store.breaks(in: data.sessions)

        let apps = (try? store.apps(from: range.from, to: range.to)) ?? []
        data.categories = AppCategory.allCases.map { category in
            let members = apps.filter { $0.category == category }
            return CategoryShare(category: category, chars: members.reduce(0) { $0 + $1.chars },
                                 activeMs: members.reduce(0) { $0 + $1.activeMs })
        }.filter { $0.chars > 0 }

        let bands: [(String, ClosedRange<TimeInterval>)] = [
            ("< 2", 0...120), ("2–5", 120...300), ("5–10", 300...600), ("10–20", 600...1200), ("20+", 1200...86400),
        ]
        data.stamina = bands.map { label, span in
            let members = data.sessions.filter { span.contains($0.duration) && ($0.duration < span.upperBound || label == "20+") }
            let chars = members.reduce(0) { $0 + $1.chars }
            let seconds = members.reduce(0) { $0 + $1.duration }
            let keys = members.reduce(0) { $0 + $1.keystrokes }
            let backspaces = members.reduce(0) { $0 + $1.backspaces }
            return StaminaBand(label: label, sessions: members.count,
                               speed: seconds > 0 ? Int(Double(chars) / (seconds / 60)) : 0,
                               correctionRate: keys > 0 ? Double(backspaces) / Double(keys) : 0)
        }
        return data
    }
}

struct WorkloadView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var data = WorkloadData()

    private struct Key: Equatable { var range: TimeRange; var revision: Int }

    var body: some View {
        Page(title: "Workload") {
            RangeBar()
            hero
            Card("Typing time") { timeChart }
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("When you type") { hoursChart }
                Card("What you work on") { categories }
            }
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("Focus") { focus }
                Card("By session length") { stamina }
            }
        }
        .task(id: Key(range: state.range, revision: state.revision)) {
            data = WorkloadData.load(state.store, range: state.range)
        }
    }

    private func clock(_ secondOfDay: Int?) -> String {
        guard let secondOfDay else { return "–" }
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(secondOfDay))
        return date.formatted(.dateTime.hour().minute().locale(locale))
    }

    private var hero: some View {
        Card {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Text(Format.duration(ms: data.totals.activeMs, locale: locale)).font(Theme.Typography.hero)
                Text("of active typing").font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
                Spacer()
                ChangeBadge(current: data.totals.activeMs, reference: data.previous.activeMs, label: "vs previous period")
            }
            Divider()
            HStack(spacing: Theme.Spacing.xl) {
                Metric(label: state.range.unit == .day ? "First key" : "Usual first key", value: clock(data.typicalStart))
                Metric(label: state.range.unit == .day ? "Last key" : "Usual last key", value: clock(data.typicalEnd))
                Metric(label: "Sessions", value: Format.number(data.sessions.count, locale: locale))
                Metric(label: "Longest session", value: Format.duration(ms: Int(data.longestSession * 1000), locale: locale))
                Metric(label: "Breaks", value: Format.number(data.breaks.count, locale: locale))
                Metric(label: "Outside work hours",
                       value: Format.percent(data.share(outsideHours: state.workStartHour, state.workEndHour), locale: locale))
            }
        }
    }

    private var timeChart: some View {
        let unit = state.range.unit
        return Chart(data.series) { point in
            BarMark(x: .value("Time", point.date, unit: unit.bucket),
                    y: .value("Minutes", Double(point.bucket.activeMs) / 60000))
                .foregroundStyle(Theme.Palette.accent)
                .cornerRadius(3)
        }
        .chartXAxis { rangeAxis(unit: unit, locale: locale) }
        .chartYAxisLabel(state.text("minutes"))
        .frame(height: 200)
        .onChartTap { date in
            if let finer = unit.finer { state.range = TimeRange(unit: finer, anchor: date) }
        }
        .emptyState(data.totals.keystrokes == 0, "No typing in this period")
    }

    private var hoursChart: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Chart {
                RectangleMark(xStart: .value("Hour", Double(state.workStartHour) - 0.5),
                              xEnd: .value("Hour", Double(state.workEndHour) - 0.5))
                    .foregroundStyle(Theme.Palette.accent.opacity(0.07))
                ForEach(data.hours) { hour in
                    BarMark(x: .value("Hour", Double(hour.index)), y: .value("Characters", hour.chars.total), width: .fixed(10))
                        .foregroundStyle(hour.index >= state.workStartHour && hour.index < state.workEndHour
                                         ? Theme.Palette.accent : Theme.Palette.secondary)
                        .cornerRadius(2)
                }
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                    AxisValueLabel { Text(verbatim: "\(value.as(Int.self) ?? 0):00") }
                }
            }
            .frame(height: 170)
            HStack(spacing: Theme.Spacing.xl) {
                LegendDot(color: Theme.Palette.accent, label: "Work hours")
                LegendDot(color: Theme.Palette.secondary, label: "Outside work hours")
                Spacer()
                Text("Weekends").font(Theme.Typography.caption).foregroundStyle(.secondary)
                Text(Format.percent(data.weekendShare, locale: locale)).font(Theme.Typography.caption).monospacedDigit()
            }
        }
    }

    private var categories: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            Chart(data.categories) { item in
                SectorMark(angle: .value("Characters", item.chars), innerRadius: .ratio(0.62), angularInset: 1.5)
                    .foregroundStyle(item.category.color)
                    .cornerRadius(3)
            }
            .frame(width: 130, height: 130)
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                let total = max(1, data.categories.reduce(0) { $0 + $1.chars })
                ForEach(data.categories) { item in
                    HStack(spacing: Theme.Spacing.s) {
                        Circle().fill(item.category.color).frame(width: 8, height: 8)
                        Text(item.category.title).lineLimit(1).fixedSize()
                        Spacer()
                        Text(Format.duration(ms: item.activeMs, locale: locale)).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                        Text(Format.percent(Double(item.chars) / Double(total), locale: locale))
                            .monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                    .font(Theme.Typography.caption)
                }
            }
        }
        .frame(minHeight: 200)
        .emptyState(data.categories.isEmpty, "No typing in this period")
    }

    private var focus: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.xl) {
                Metric(label: "In sessions of 5+ minutes", value: Format.percent(data.focusShare, locale: locale))
                Metric(label: "Sessions per typing hour",
                       value: data.sessionsPerHour.formatted(.number.precision(.fractionLength(1)).locale(locale)))
            }
            HStack(spacing: Theme.Spacing.xl) {
                Metric(label: "Average break",
                       value: data.breaks.count > 0
                           ? Format.duration(ms: Int(data.breaks.totalSeconds / Double(data.breaks.count) * 1000), locale: locale) : "–")
                Metric(label: "Longest break", value: data.breaks.count > 0
                    ? Format.duration(ms: Int(data.breaks.longestSeconds * 1000), locale: locale) : "–")
            }
            Text("A session is a run of typing in one app with no pause over 30 seconds.")
                .font(Theme.Typography.caption).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 170, alignment: .top)
    }

    private var stamina: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("Minutes").frame(width: 70, alignment: .leading)
                Text("Sessions").frame(width: 70, alignment: .trailing)
                Text("Speed").frame(maxWidth: .infinity, alignment: .trailing)
                Text("Corrected").frame(width: 80, alignment: .trailing)
            }
            .font(Theme.Typography.caption).foregroundStyle(.secondary)
            let maxSpeed = max(1, data.stamina.map(\.speed).max() ?? 1)
            ForEach(data.stamina) { band in
                HStack {
                    Text(verbatim: band.label).frame(width: 70, alignment: .leading)
                    Text(Format.number(band.sessions, locale: locale)).frame(width: 70, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    HStack(spacing: Theme.Spacing.s) {
                        ProportionBar(fraction: Double(band.speed) / Double(maxSpeed))
                        Text(Format.number(band.speed, locale: locale)).frame(width: 36, alignment: .trailing)
                    }
                    Text(Format.percent(band.correctionRate, locale: locale)).frame(width: 80, alignment: .trailing)
                }
                .font(Theme.Typography.caption).monospacedDigit()
                .opacity(band.sessions == 0 ? 0.35 : 1)
            }
        }
        .frame(minHeight: 170, alignment: .top)
    }
}

struct LegendDot: View {
    let color: Color
    let label: LocalizedStringKey

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(Theme.Typography.caption).foregroundStyle(.secondary)
        }
    }
}
