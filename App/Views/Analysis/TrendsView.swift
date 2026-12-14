import Charts
import SwiftUI
import TypeTraceKit

struct TrendsData {
    var totals = Store.Totals()
    var previous = Store.Totals()
    var series: [SeriesPoint] = []
    var sources: [InputSourceTotal] = []
    var heat: [HeatDay] = []
    var percentile: Double?
    var bestDay: (date: Date, chars: Int)?
    var activeDays = 0

    struct HeatDay: Identifiable {
        var date: Date
        var chars: Int
        var week: Int
        var weekday: Int
        var id: Date { date }
    }

    static func load(_ store: Store, range: TimeRange) -> TrendsData {
        var data = TrendsData()
        data.totals = (try? store.totals(from: range.from, to: range.to)) ?? .init()
        data.previous = (try? store.totals(from: range.previous.from, to: range.previous.to)) ?? .init()
        data.series = Series.load(store, range: range)
        data.sources = (try? store.inputSources(from: range.from, to: range.to)) ?? []

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = calendar.date(byAdding: .weekOfYear, value: -52, to: weekStart) ?? today
        let days = (try? store.days(from: first.timeIntervalSince1970, to: today.timeIntervalSince1970 + 86400)) ?? []
        let byNumber = Dictionary(uniqueKeysWithValues: days.map { ($0.index, $0.chars.total) })
        var date = first
        while date <= today {
            let offset = calendar.dateComponents([.day], from: first, to: date).day ?? 0
            data.heat.append(HeatDay(date: date, chars: byNumber[Series.dayNumber(date)] ?? 0,
                                     week: offset / 7, weekday: offset % 7))
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? today.addingTimeInterval(86400)
        }

        let inRange = (try? store.days(from: range.from, to: range.to)) ?? []
        data.activeDays = inRange.filter { $0.chars.total > 0 }.count
        if let best = data.series.max(by: { $0.bucket.chars.total < $1.bucket.chars.total }),
           best.bucket.chars.total > 0, range.unit == .week || range.unit == .month {
            data.bestDay = (best.date, best.bucket.chars.total)
        } else if range.unit == .year, let best = inRange.max(by: { $0.chars.total < $1.chars.total }), best.chars.total > 0 {
            // Day numbers count whole days since 1970 in local time; noon avoids any edge.
            let noon = Date(timeIntervalSince1970: Double(best.index) * 86400 + 43200
                            - Double(TimeZone.current.secondsFromGMT()))
            data.bestDay = (noon, best.chars.total)
        }
        if range.unit == .day {
            let history = data.heat.filter { $0.chars > 0 && !calendar.isDate($0.date, inSameDayAs: range.anchor) }.map(\.chars)
            data.percentile = Percentile.rank(of: data.totals.chars.total, in: history)
        }
        return data
    }
}

struct TrendsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var data = TrendsData()

    private struct Key: Equatable { var range: TimeRange; var revision: Int }

    var body: some View {
        Page(title: "Trends") {
            RangeBar()
            hero
            Card("Output") { outputChart }
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("Mix") { mix }
                Card("Editing") { editing }
                Card("In perspective") { perspective }
            }
            Card("Past year") { heatmap }
        }
        .task(id: Key(range: state.range, revision: state.revision)) {
            data = TrendsData.load(state.store, range: state.range)
        }
    }

    private var hero: some View {
        Card {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                Text(Format.number(data.totals.chars.total, locale: locale)).font(Theme.Typography.hero)
                    .contentTransition(.numericText())
                Text("characters").font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
                Spacer()
                ChangeBadge(current: data.totals.chars.total, reference: data.previous.chars.total,
                            label: "vs previous period")
            }
            if data.totals.estimatedChars > 0 {
                EstimateNote(estimated: data.totals.estimatedChars, total: data.totals.chars.total)
            }
            Divider()
            HStack(spacing: Theme.Spacing.xl) {
                Metric(label: "Net output", value: Format.number(data.totals.netChars, locale: locale))
                Metric(label: "Kept", value: Format.percent(data.totals.chars.total > 0
                    ? Double(data.totals.netChars) / Double(data.totals.chars.total) : 0, locale: locale))
                if state.range.unit != .day {
                    Metric(label: "Per active day",
                           value: Format.number(data.activeDays > 0 ? data.totals.chars.total / data.activeDays : 0, locale: locale))
                    if let best = data.bestDay {
                        Metric(label: "Best day", value: "\(Format.number(best.chars, locale: locale)) · \(best.date.formatted(.dateTime.month().day().locale(locale)))")
                    }
                }
                Metric(label: "Key presses", value: Format.number(data.totals.keystrokes, locale: locale))
            }
        }
    }

    private var outputChart: some View {
        let unit = state.range.unit
        return Chart(data.series) { point in
            BarMark(x: .value("Time", point.date, unit: unit.bucket), y: .value("Characters", point.bucket.chars.han))
                .foregroundStyle(by: .value("Kind", state.text("Chinese")))
            BarMark(x: .value("Time", point.date, unit: unit.bucket),
                    y: .value("Characters", point.bucket.chars.total - point.bucket.chars.han))
                .foregroundStyle(by: .value("Kind", state.text("Other")))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: [state.text("Chinese"), state.text("Other")],
                                   range: [Theme.Palette.accent, Theme.Palette.accent.opacity(0.45)])
        .chartXAxis { rangeAxis(unit: unit, locale: locale) }
        .frame(height: 220)
        .onChartTap { date in
            if let finer = unit.finer { state.range = TimeRange(unit: finer, anchor: date) }
        }
        .emptyState(data.totals.keystrokes == 0, "No typing in this period")
        .help(unit.finer == nil ? "" : "Click a bar to look closer")
    }

    private var mix: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            let total = max(1, data.totals.chars.total)
            ShareRow(label: "Chinese", value: data.totals.chars.han, total: total, color: Theme.Palette.accent)
            ShareRow(label: "Letters", value: data.totals.chars.latin, total: total, color: Theme.Palette.series[1])
            ShareRow(label: "Digits & symbols", value: data.totals.chars.digit + data.totals.chars.other, total: total,
                     color: Theme.Palette.series[3])
            Divider()
            Text("Input methods").font(Theme.Typography.caption).foregroundStyle(.secondary)
            ForEach(data.sources.prefix(4)) { source in
                HStack {
                    Text(InputSourceName.short(source.id)).lineLimit(1)
                    Spacer()
                    Text(Format.percent(Double(source.chars) / Double(total), locale: locale))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .font(Theme.Typography.caption)
            }
        }
        .frame(minHeight: 190, alignment: .top)
    }

    private var editing: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            CountRow(symbol: "delete.left", label: "Corrections", value: data.totals.backspaces)
            CountRow(symbol: "doc.on.clipboard", label: "Pastes", value: data.totals.pastes)
            CountRow(symbol: "doc.on.doc", label: "Copies", value: data.totals.copies)
            CountRow(symbol: "scissors", label: "Cuts", value: data.totals.cuts)
            CountRow(symbol: "arrow.uturn.backward", label: "Undos", value: data.totals.undos)
            Divider()
            CountRow(symbol: "text.insert", label: "Pasted characters", value: data.totals.pastedChars)
        }
        .frame(minHeight: 190, alignment: .top)
    }

    private var perspective: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            let chars = data.totals.chars.total
            Metric(label: "A4 pages", value: (Double(chars) / 800).formatted(.number.precision(.fractionLength(1)).locale(locale)))
            Metric(label: "Of a 200,000-character book", value: Format.percent(Double(chars) / 200_000, locale: locale))
            if let p = data.percentile {
                Metric(label: "More than this share of your days", value: Format.percent(p, locale: locale))
            }
        }
        .frame(minHeight: 190, alignment: .top)
    }

    private var heatmap: some View {
        let maxChars = max(1, data.heat.map(\.chars).max() ?? 1)
        let weeks = (data.heat.map(\.week).max() ?? 0) + 1
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            GeometryReader { geo in
                let cell = min(16, (geo.size.width - CGFloat(weeks - 1) * 3) / CGFloat(weeks))
                HStack(alignment: .top, spacing: 3) {
                    ForEach(0..<weeks, id: \.self) { week in
                        VStack(spacing: 3) {
                            ForEach(data.heat.filter { $0.week == week }) { day in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(day.chars == 0 ? Theme.Palette.hairline
                                          : Theme.Palette.accent.opacity(0.2 + 0.8 * Double(day.chars) / Double(maxChars)))
                                    .frame(width: cell, height: cell)
                                    .help("\(day.date.formatted(.dateTime.month().day().year().locale(locale))) · \(Format.number(day.chars, locale: locale))")
                                    .onTapGesture { state.range = TimeRange(unit: .day, anchor: day.date) }
                            }
                        }
                    }
                }
            }
            .frame(height: 7 * 16 + 6 * 3)
            HStack(spacing: Theme.Spacing.xs) {
                Text("Less").font(Theme.Typography.caption).foregroundStyle(.secondary)
                ForEach([0.0, 0.2, 0.45, 0.7, 1.0], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3).fill(level == 0 ? Theme.Palette.hairline : Theme.Palette.accent.opacity(level))
                        .frame(width: 12, height: 12)
                }
                Text("More").font(Theme.Typography.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ShareRow: View {
    @Environment(\.locale) private var locale
    let label: LocalizedStringKey
    let value: Int
    let total: Int
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Text(label)
                Spacer()
                Text(Format.number(value, locale: locale)).monospacedDigit().foregroundStyle(.secondary)
                Text(Format.percent(Double(value) / Double(max(1, total)), locale: locale))
                    .monospacedDigit().foregroundStyle(.tertiary).frame(width: 40, alignment: .trailing)
            }
            .font(Theme.Typography.caption)
            ProportionBar(fraction: Double(value) / Double(max(1, total)), color: color)
        }
    }
}

struct CountRow: View {
    @Environment(\.locale) private var locale
    let symbol: String
    let label: LocalizedStringKey
    let value: Int

    var body: some View {
        HStack {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(label)
            Spacer()
            Text(Format.number(value, locale: locale)).monospacedDigit()
        }
        .font(Theme.Typography.caption)
    }
}

enum InputSourceName {
    /// A short readable name for an input source id, e.g. "com.apple.keylayout.ABC" → "ABC".
    static func short(_ id: String) -> String {
        let known: [(String, String)] = [
            ("SCIM.ITABC", "简体拼音"), ("SCIM.Shuangpin", "双拼"), ("SCIM.WBX", "五笔"), ("TCIM", "繁體中文"),
            ("sogou", "搜狗输入法"), ("wetype", "微信输入法"), ("baidu", "百度输入法"), ("Squirrel", "鼠须管"),
            ("Kotoeri", "日本語"), ("Korean", "한국어"),
        ]
        if let match = known.first(where: { id.localizedCaseInsensitiveContains($0.0) }) { return match.1 }
        return id.split(separator: ".").last.map(String.init) ?? id
    }
}
