import Charts
import SwiftUI
import TypeTraceKit

struct TodayData {
    var today = Store.Totals()
    var yesterday = Store.Totals()
    var hours: [Bucket] = []
    var apps: [AppTotal] = []
    var week: [DayPoint] = []
    var dailyAverage = 0

    struct DayPoint: Identifiable {
        var date: Date
        var chars: Int
        var isToday: Bool
        var id: Date { date }
    }

    static func load(_ store: Store, now: Date = Date()) -> TodayData {
        var data = TodayData()
        let start = Day.start(of: now), end = start + 86400
        data.today = (try? store.totals(from: start, to: end)) ?? .init()
        data.yesterday = (try? store.totals(from: Day.start(daysAgo: 1, from: now), to: start)) ?? .init()
        let sparse = (try? store.hours(ofDay: Series.dayNumber(Date(timeIntervalSince1970: start)))) ?? []
        data.hours = (0..<24).map { hour in sparse.first { $0.index == hour } ?? Bucket(index: hour) }
        data.apps = (try? store.apps(from: start, to: end)) ?? []

        let monthStart = Day.start(daysAgo: 30, from: now)
        let days = (try? store.days(from: monthStart, to: end)) ?? []
        let past = days.filter { Double($0.index) * 86400 < start + Double(TimeZone.current.secondsFromGMT(for: now)) }
        let pastTotals = past.map(\.chars.total).filter { $0 > 0 }
        data.dailyAverage = pastTotals.isEmpty ? 0 : pastTotals.reduce(0, +) / pastTotals.count

        let calendar = Calendar.current
        data.week = (0..<7).reversed().map { ago in
            let date = Date(timeIntervalSince1970: Day.start(daysAgo: ago, from: now))
            let number = Store.localDayNumber(time: date.timeIntervalSince1970 + 43200,
                                              offset: TimeZone.current.secondsFromGMT(for: date))
            let chars = days.first { $0.index == number }?.chars.total ?? 0
            return DayPoint(date: date, chars: chars, isToday: calendar.isDate(date, inSameDayAs: now))
        }
        return data
    }
}

struct TodayView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var data = TodayData()

    var body: some View {
        Page(title: "Today", subtitle: Date().formatted(.dateTime.weekday(.wide).month().day().locale(locale))) {
            StatusBanners()
            hero
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("Through the day") { hourChart }
            }
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("Apps") { appList }
                Card("Last 7 days") { weekChart }
            }
        }
        .task(id: [state.revision, state.todayNumber]) { data = TodayData.load(state.store) }
    }

    private var hero: some View {
        Card {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Text(Format.number(data.today.chars.total, locale: locale))
                    .font(Theme.Typography.hero)
                    .contentTransition(.numericText())
                Text("characters")
                    .font(Theme.Typography.cardTitle)
                    .foregroundStyle(.secondary)
                Spacer()
                ChangeBadge(current: data.today.chars.total, reference: data.yesterday.chars.total,
                            label: "vs yesterday")
            }
            if data.today.estimatedChars > 0 {
                EstimateNote(estimated: data.today.estimatedChars, total: data.today.chars.total)
            }
            Divider()
            HStack(spacing: Theme.Spacing.xl) {
                Metric(label: "Net output", value: Format.number(data.today.netChars, locale: locale))
                Metric(label: "Typing time", value: Format.duration(ms: data.today.activeMs, locale: locale))
                Metric(label: "Speed (chars/min)",
                       value: Format.number(Format.speed(chars: data.today.chars.total, activeMs: data.today.activeMs),
                                            locale: locale))
                Metric(label: "Corrections", value: Format.number(data.today.backspaces, locale: locale))
                if let first = data.today.firstKey, let last = data.today.lastKey {
                    Metric(label: "First – last key",
                           value: "\(Format.clock(first, locale: locale)) – \(Format.clock(last, locale: locale))")
                }
            }
        }
    }

    private var hourChart: some View {
        Chart(data.hours) { hour in
            BarMark(x: .value("Hour", hour.index), y: .value("Characters", hour.chars.han), width: .fixed(16))
                .foregroundStyle(by: .value("Kind", state.text("Chinese")))
            BarMark(x: .value("Hour", hour.index), y: .value("Characters", hour.chars.total - hour.chars.han),
                    width: .fixed(16))
                .foregroundStyle(by: .value("Kind", state.text("Other")))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: [state.text("Chinese"), state.text("Other")],
                                   range: [Theme.Palette.accent, Theme.Palette.accent.opacity(0.45)])
        .chartXScale(domain: -0.5...23.5)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                AxisValueLabel { Text("\(value.as(Int.self) ?? 0):00") }
            }
        }
        .frame(height: 180)
        .emptyState(data.today.keystrokes == 0, "Nothing typed yet today")
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            let top = Array(data.apps.prefix(5))
            let maxChars = max(1, top.map(\.chars).max() ?? 1)
            ForEach(Array(top.enumerated()), id: \.element.id) { index, app in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack {
                        Text(app.displayName).lineLimit(1)
                        Spacer()
                        Text(Format.number(app.chars, locale: locale)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(Theme.Typography.caption)
                    ProportionBar(fraction: Double(app.chars) / Double(maxChars),
                                  color: Theme.Palette.series[index % Theme.Palette.series.count])
                }
            }
        }
        .frame(minHeight: 150, alignment: .top)
        .emptyState(data.apps.isEmpty, "No apps yet")
    }

    private var weekChart: some View {
        Chart(data.week) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Characters", day.chars), width: .ratio(0.6))
                .cornerRadius(3)
                .foregroundStyle(day.isToday ? Theme.Palette.accent : Theme.Palette.accent.opacity(0.45))
            if data.dailyAverage > 0 {
                RuleMark(y: .value("Average", data.dailyAverage))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow).locale(locale))
            }
        }
        .frame(height: 150)
    }
}
