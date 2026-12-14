import SwiftUI
import TypeTraceKit

struct ReportData {
    var totals = Store.Totals()
    var previous = Store.Totals()
    var days: [Bucket] = []
    var months: [SeriesPoint] = []
    var apps: [AppTotal] = []
    var busiestHour: Int?
    var busiestDay: (date: Date, chars: Int)?
    var longestStreak = 0
    var activeDays: Int { days.filter { $0.chars.total > 0 }.count }

    static func date(ofDay number: Int) -> Date {
        Date(timeIntervalSince1970: Double(number) * 86400 + 43200 - Double(TimeZone.current.secondsFromGMT()))
    }

    static func load(_ store: Store, range: TimeRange) -> ReportData {
        var data = ReportData()
        data.totals = (try? store.totals(from: range.from, to: range.to)) ?? .init()
        data.previous = (try? store.totals(from: range.previous.from, to: range.previous.to)) ?? .init()
        let first = Series.dayNumber(range.interval.start)
        let last = Series.dayNumber(range.interval.end.addingTimeInterval(-43200))
        data.days = (try? store.days(firstDay: first, lastDay: last)) ?? []
        data.apps = (try? store.apps(from: range.from, to: range.to)) ?? []
        data.busiestHour = ((try? store.hoursOfDay(from: range.from, to: range.to)) ?? [])
            .max { $0.chars.total < $1.chars.total }?.index
        if let best = data.days.max(by: { $0.chars.total < $1.chars.total }), best.chars.total > 0 {
            data.busiestDay = (date(ofDay: best.index), best.chars.total)
        }
        var streak = 0, previous: Int?
        for day in data.days where day.chars.total > 0 {
            streak = previous == day.index - 1 ? streak + 1 : 1
            data.longestStreak = max(data.longestStreak, streak)
            previous = day.index
        }
        if range.unit == .year { data.months = Series.load(store, range: range) }
        return data
    }
}

struct ReportsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case summary, year, calendar
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var tab: Tab

    init(initialTab: Tab = .summary) {
        _tab = State(initialValue: initialTab)
    }

    @State private var data = ReportData()
    @State private var yearData = ReportData()
    @State private var monthAnchor = Date()
    // Reports keeps its own periods, so browsing here never moves the other pages.
    @State private var summaryRange = TimeRange(unit: .week, anchor: Date())
    @State private var yearAnchor = Date()
    @State private var calendarDays: [Int: Bucket] = [:]
    @State private var saveError: String?

    private struct Key: Equatable { var range: TimeRange; var year: Date; var revision: Int; var month: Date }

    private var yearRange: TimeRange { TimeRange(unit: .year, anchor: yearAnchor) }

    var body: some View {
        Page(title: "Reports") {
            Picker("", selection: $tab) {
                Text("Summary").tag(Tab.summary)
                Text("Year in review").tag(Tab.year)
                Text("Calendar").tag(Tab.calendar)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            switch tab {
            case .summary: summary
            case .year: yearInReview
            case .calendar: calendar
            }
            if let saveError {
                Text(verbatim: saveError).font(Theme.Typography.caption).foregroundStyle(Theme.Palette.secondary)
            }
        }
        .task(id: Key(range: summaryRange, year: yearAnchor, revision: state.revision, month: monthAnchor)) {
            data = ReportData.load(state.store, range: summaryRange)
            yearData = ReportData.load(state.store, range: yearRange)
            let month = TimeRange(unit: .month, anchor: monthAnchor)
            let days = (try? state.store.days(firstDay: Series.dayNumber(month.interval.start),
                                              lastDay: Series.dayNumber(month.interval.end.addingTimeInterval(-43200)))) ?? []
            calendarDays = Dictionary(uniqueKeysWithValues: days.map { ($0.index, $0) })
        }
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.m) {
                Picker("", selection: $summaryRange.unit) {
                    Text("Week").tag(RangeUnit.week)
                    Text("Month").tag(RangeUnit.month)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { summaryRange = summaryRange.shifted(by: -1) } label: { Image(systemName: "chevron.left") }
                Text(summaryRange.title(locale: locale)).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
                Button { summaryRange = summaryRange.shifted(by: 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(summaryRange.isCurrent)
                Spacer()
            }
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(summaryRange.unit == .week ? "Weekly report" : "Monthly report")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    ChangeBadge(current: data.totals.chars.total, reference: data.previous.chars.total, label: "vs previous period")
                }
                HStack(spacing: Theme.Spacing.xl) {
                    Metric(label: "Characters", value: Format.number(data.totals.chars.total, locale: locale))
                    Metric(label: "Net output", value: Format.number(data.totals.netChars, locale: locale))
                    Metric(label: "Typing time", value: Format.duration(ms: data.totals.activeMs, locale: locale))
                    Metric(label: "Active days", value: Format.number(data.activeDays, locale: locale))
                    Metric(label: "Speed (chars/min)",
                           value: Format.number(Format.speed(chars: data.totals.chars.total, activeMs: data.totals.activeMs), locale: locale))
                }
                Divider()
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    if let best = data.busiestDay {
                        Highlight(symbol: "calendar", label: "Busiest day",
                                  value: "\(best.date.formatted(.dateTime.weekday(.wide).month().day().locale(locale))) · \(Format.number(best.chars, locale: locale))")
                    }
                    if let hour = data.busiestHour {
                        Highlight(symbol: "clock", label: "Busiest hour", value: hourSpan(hour))
                    }
                    if let app = data.apps.first {
                        Highlight(symbol: "square.grid.2x2", label: "Most used app",
                                  value: "\(app.displayName) · \(Format.percent(Double(app.chars) / Double(max(1, data.totals.chars.total)), locale: locale))")
                    }
                    Highlight(symbol: "character.textbox", label: "Chinese share",
                              value: Format.percent(Double(data.totals.chars.han) / Double(max(1, data.totals.chars.total)), locale: locale))
                    Highlight(symbol: "delete.left", label: "Corrections per 1,000 keys",
                              value: Format.number(data.totals.keystrokes > 0 ? data.totals.backspaces * 1000 / data.totals.keystrokes : 0, locale: locale))
                    Highlight(symbol: "flame", label: "Longest run of active days", value: Format.number(data.longestStreak, locale: locale))
                }
            }
            .emptyState(data.totals.keystrokes == 0, "No typing in this period")
        }
    }

    private func hourSpan(_ hour: Int) -> String {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(hour) * 3600)
        let style = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        return "\(start.formatted(style)) – \(start.addingTimeInterval(3600).formatted(style))"
    }

    // MARK: Year in review

    private var poster: some View {
        YearPoster(year: yearRange.title(locale: locale), data: yearData, locale: locale, text: state.text)
    }

    private var yearInReview: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.m) {
                Button { yearAnchor = yearRange.shifted(by: -1).anchor } label: { Image(systemName: "chevron.left") }
                Text(yearRange.title(locale: locale)).font(.system(size: 13, weight: .medium))
                Button { yearAnchor = yearRange.shifted(by: 1).anchor } label: { Image(systemName: "chevron.right") }
                    .disabled(yearRange.isCurrent)
                Spacer()
                Button("Save image…") { savePoster() }.buttonStyle(.borderedProminent)
            }
            poster
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .frame(maxWidth: .infinity)
            Text("The image contains numbers only, never text you typed.")
                .font(Theme.Typography.caption).foregroundStyle(.tertiary)
        }
    }

    private func savePoster() {
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            saveError = state.text("The image could not be created.")
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "TypeTrace-\(yearRange.title(locale: Locale(identifier: "en"))).png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: Calendar

    private var calendar: some View {
        let month = TimeRange(unit: .month, anchor: monthAnchor)
        let cal = Calendar.current
        let firstWeekday = (cal.component(.weekday, from: month.interval.start) - cal.firstWeekday + 7) % 7
        let dayCount = cal.range(of: .day, in: .month, for: monthAnchor)?.count ?? 30
        let maxChars = max(1, calendarDays.values.map(\.chars.total).max() ?? 1)
        let symbols = { () -> [String] in
            var c = Calendar.current
            c.locale = locale
            let s = c.veryShortStandaloneWeekdaySymbols
            return Array(s[(cal.firstWeekday - 1)...] + s[..<(cal.firstWeekday - 1)])
        }()
        return VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.m) {
                Button { monthAnchor = month.shifted(by: -1).anchor } label: { Image(systemName: "chevron.left") }
                Text(month.title(locale: locale)).font(.system(size: 13, weight: .medium)).frame(minWidth: 130)
                Button { monthAnchor = month.shifted(by: 1).anchor } label: { Image(systemName: "chevron.right") }
                    .disabled(month.isCurrent)
                Spacer()
            }
            Card {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.s), count: 7), spacing: Theme.Spacing.s) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                        Text(verbatim: symbol).font(Theme.Typography.caption).foregroundStyle(.secondary)
                    }
                    // Distinct id spaces: blanks and days must never share an id inside one grid.
                    ForEach((0..<firstWeekday).map { "blank-\($0)" }, id: \.self) { _ in Color.clear.frame(height: 64) }
                    ForEach((1...dayCount).map { DayCell(number: $0) }) { cell in
                        let dayOfMonth = cell.number
                        let date = cal.date(byAdding: .day, value: dayOfMonth - 1, to: month.interval.start) ?? monthAnchor
                        let chars = calendarDays[Series.dayNumber(date)]?.chars.total ?? 0
                        Button {
                            state.range = TimeRange(unit: .day, anchor: date)
                            state.requestedRoute = .trends
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(dayOfMonth)").font(Theme.Typography.caption)
                                    .foregroundStyle(cal.isDateInToday(date) ? Theme.Palette.accent : .secondary)
                                    .fontWeight(cal.isDateInToday(date) ? .bold : .regular)
                                Spacer(minLength: 0)
                                if chars > 0 {
                                    Text(chars.formatted(.number.notation(.compactName).locale(locale)))
                                        .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                                }
                            }
                            .padding(Theme.Spacing.s)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                            .background(chars == 0 ? Theme.Palette.hairline.opacity(0.6)
                                        : Theme.Palette.accent.opacity(0.1 + 0.5 * Double(chars) / Double(maxChars)),
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(date > Date())
                        .opacity(date > Date() ? 0.4 : 1)
                    }
                }
                Text("Click a day to open it in Trends.").font(Theme.Typography.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

struct DayCell: Identifiable {
    let number: Int
    var id: String { "day-\(number)" }
}

struct Highlight: View {
    let symbol: String
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(Theme.Palette.accent)
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: value).fontWeight(.medium).monospacedDigit()
        }
        .font(.system(size: 13))
    }
}

/// The shareable year summary. Fixed size, fixed colours (it is exported as an
/// image), and built from plain shapes so it renders identically offscreen.
struct YearPoster: View {
    let year: String
    let data: ReportData
    let locale: Locale
    let text: (String) -> String

    var body: some View {
        let chars = data.totals.chars.total
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text(verbatim: "TypeTrace").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(verbatim: year).font(.system(size: 15, weight: .semibold))
            }
            .opacity(0.85)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: Format.number(chars, locale: locale))
                    .font(.system(size: 76, weight: .bold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                Text(verbatim: text("characters typed this year")).font(.system(size: 17, weight: .medium)).opacity(0.85)
            }
            HStack(spacing: 14) {
                tile(text("Books' worth"), (Double(chars) / 200_000).formatted(.number.precision(.fractionLength(1)).locale(locale)))
                tile(text("Typing time"), Format.duration(ms: data.totals.activeMs, locale: locale))
                tile(text("Active days"), Format.number(data.activeDays, locale: locale))
                tile(text("Longest streak"), Format.number(data.longestStreak, locale: locale))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: text("Month by month")).font(.system(size: 13, weight: .medium)).opacity(0.8)
                let maxMonth = max(1, data.months.map(\.bucket.chars.total).max() ?? 1)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(data.months) { month in
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white)
                                .opacity(month.bucket.chars.total == 0 ? 0.18 : 0.95)
                                .frame(height: max(4, 110 * CGFloat(month.bucket.chars.total) / CGFloat(maxMonth)))
                            Text(verbatim: month.date.formatted(.dateTime.month(.narrow).locale(locale)))
                                .font(.system(size: 11)).opacity(0.75)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 132, alignment: .bottom)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: text("Top apps")).font(.system(size: 13, weight: .medium)).opacity(0.8)
                    ForEach(Array(data.apps.prefix(3).enumerated()), id: \.offset) { index, app in
                        HStack {
                            Text(verbatim: "\(index + 1)  \(app.displayName)").lineLimit(1)
                            Spacer()
                            Text(verbatim: Format.percent(Double(app.chars) / Double(max(1, chars)), locale: locale))
                        }
                        .font(.system(size: 15, weight: .medium)).monospacedDigit()
                    }
                }
                .padding(16).frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: text("Busiest day")).font(.system(size: 13, weight: .medium)).opacity(0.8)
                    if let best = data.busiestDay {
                        Text(verbatim: best.date.formatted(.dateTime.month(.wide).day().locale(locale)))
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                        Text(verbatim: "\(Format.number(best.chars, locale: locale)) \(text("characters"))")
                            .font(.system(size: 15, weight: .medium)).opacity(0.85)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .foregroundStyle(.white)
        .padding(36)
        .frame(width: 640, height: 720)
        .background(LinearGradient(colors: [Color(red: 0.43, green: 0.49, blue: 0.97), Color(red: 0.24, green: 0.27, blue: 0.72)],
                                   startPoint: .top, endPoint: .bottom))
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: value).font(.system(size: 22, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: label).font(.system(size: 12)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
