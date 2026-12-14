import Charts
import SwiftUI
import TypeTraceKit

struct KeyCap: Identifiable {
    var code: UInt16?
    var label: String
    var width: CGFloat = 1
    var id: String { "\(code.map(String.init) ?? "x")-\(label)" }

    /// The ANSI layout. Modifier keys carry no code: they are never recorded.
    static let rows: [[KeyCap]] = [
        zip([50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24] as [UInt16],
            ["`", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="]).map { KeyCap(code: $0, label: $1) }
            + [KeyCap(code: 51, label: "⌫", width: 1.5)],
        [KeyCap(code: 48, label: "⇥", width: 1.5)]
            + zip([12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42] as [UInt16],
                  ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "\\"]).map { KeyCap(code: $0, label: $1) },
        [KeyCap(code: nil, label: "⇪", width: 1.75)]
            + zip([0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39] as [UInt16],
                  ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'"]).map { KeyCap(code: $0, label: $1) }
            + [KeyCap(code: 36, label: "⏎", width: 1.75)],
        [KeyCap(code: nil, label: "⇧", width: 2.25)]
            + zip([6, 7, 8, 9, 11, 45, 46, 43, 47, 44] as [UInt16],
                  ["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"]).map { KeyCap(code: $0, label: $1) }
            + [KeyCap(code: nil, label: "⇧", width: 2.25)],
        [KeyCap(code: nil, label: "", width: 4.25), KeyCap(code: 49, label: "␣", width: 6), KeyCap(code: nil, label: "", width: 4.25)],
    ]

    static let labels: [UInt16: String] = Dictionary(
        rows.flatMap { $0 }.compactMap { cap in cap.code.map { ($0, cap.label) } }, uniquingKeysWith: { a, _ in a })
}

struct KeyboardView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case presses, corrected
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var keys: [UInt16: KeyTotal] = [:]
    @State private var hours: [Bucket] = []
    @State private var mode = Mode.presses

    private struct Key: Equatable { var range: TimeRange; var revision: Int }

    var body: some View {
        Page(title: "Keyboard") {
            RangeBar()
            Card {
                HStack {
                    Text(mode == .presses ? "How often each key is pressed" : "How often a key is followed by Backspace")
                        .font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $mode) {
                        Text("Presses").tag(Mode.presses)
                        Text("Corrected").tag(Mode.corrected)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                }
                keyboard
                Text("Keys are shown by position on a standard layout. Modifier keys are not recorded.")
                    .font(Theme.Typography.caption).foregroundStyle(.tertiary)
            }
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                Card("Most pressed") { ranking(Array(keys.values.sorted { $0.presses > $1.presses }.prefix(8)), corrected: false) }
                Card("Most corrected") {
                    ranking(Array(keys.values.filter { $0.presses >= 30 && $0.keyCode != 51 }
                        .sorted { $0.correctionRate > $1.correctionRate }.prefix(8)), corrected: true)
                }
            }
            Card("Speed and corrections through the day") { hourChart }
        }
        .task(id: Key(range: state.range, revision: state.revision)) {
            let from = Store.dayString(time: state.range.from, offset: TimeZone.current.secondsFromGMT(for: state.range.interval.start))
            let end = state.range.interval.end.addingTimeInterval(-1)
            let to = Store.dayString(time: end.timeIntervalSince1970, offset: TimeZone.current.secondsFromGMT(for: end))
            let totals = (try? state.store.keyTotals(fromDay: from, toDay: to)) ?? []
            keys = Dictionary(uniqueKeysWithValues: totals.map { ($0.keyCode, $0) })
            let sparse = (try? state.store.hoursOfDay(from: state.range.from, to: state.range.to)) ?? []
            hours = sparse.filter { $0.activeMs >= 60_000 }
        }
    }

    private var keyboard: some View {
        let maxPresses = max(1, keys.values.map(\.presses).max() ?? 1)
        let maxRate = max(0.01, keys.values.filter { $0.presses >= 30 && $0.keyCode != 51 }.map(\.correctionRate).max() ?? 0.01)
        return GeometryReader { geo in
            let unit = (geo.size.width - 81) / 14.5
            VStack(spacing: 6) {
                ForEach(Array(KeyCap.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cap in
                            let total = cap.code.flatMap { keys[$0] }
                            let level: Double = {
                                guard let total else { return 0 }
                                return mode == .presses ? Double(total.presses) / Double(maxPresses)
                                    : (total.presses >= 30 && total.keyCode != 51 ? total.correctionRate / maxRate : 0)
                            }()
                            let tint = mode == .presses ? Theme.Palette.accent : Theme.Palette.secondary
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(cap.code == nil ? Theme.Palette.hairline.opacity(0.5)
                                      : tint.opacity(0.08 + 0.92 * min(1, level)))
                                .overlay(Text(verbatim: cap.label).font(.system(size: 13, weight: .medium, design: .rounded))
                                    .foregroundStyle(level > 0.55 ? .white : .primary.opacity(cap.code == nil ? 0.25 : 0.8)))
                                .frame(width: max(0, unit * cap.width + 6 * (cap.width - 1)), height: 44)
                                .help(tooltip(cap, total))
                        }
                    }
                }
            }
        }
        .frame(height: 5 * 44 + 4 * 6)
    }

    private func tooltip(_ cap: KeyCap, _ total: KeyTotal?) -> String {
        guard let total else { return "" }
        return "\(cap.label)  ·  \(Format.number(total.presses, locale: locale))  ·  \(Format.percent(total.correctionRate, locale: locale))"
    }

    private func ranking(_ items: [KeyTotal], corrected: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            let top = corrected ? (items.first?.correctionRate ?? 1) : Double(items.first?.presses ?? 1)
            ForEach(items) { item in
                HStack(spacing: Theme.Spacing.m) {
                    Text(verbatim: KeyCap.labels[item.keyCode] ?? "#\(item.keyCode)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded)).frame(width: 24)
                    ProportionBar(fraction: (corrected ? item.correctionRate : Double(item.presses)) / max(0.0001, top),
                                  color: corrected ? Theme.Palette.secondary : Theme.Palette.accent)
                    Text(corrected ? Format.percent(item.correctionRate, locale: locale) : Format.number(item.presses, locale: locale))
                        .font(Theme.Typography.caption).monospacedDigit().frame(width: 64, alignment: .trailing)
                }
            }
        }
        .frame(minHeight: 150, alignment: .top)
        .emptyState(items.isEmpty, "Not enough typing yet")
    }

    private var hourChart: some View {
        Chart(hours) { hour in
            LineMark(x: .value("Hour", hour.index), y: .value("Speed", Format.speed(chars: hour.chars.total, activeMs: hour.activeMs)))
                .foregroundStyle(by: .value("Series", state.text("Speed (chars/min)")))
                .interpolationMethod(.catmullRom)
            PointMark(x: .value("Hour", hour.index), y: .value("Speed", Format.speed(chars: hour.chars.total, activeMs: hour.activeMs)))
                .foregroundStyle(by: .value("Series", state.text("Speed (chars/min)")))
            BarMark(x: .value("Hour", hour.index),
                    y: .value("Rate", hour.keystrokes > 0 ? Double(hour.backspaces) / Double(hour.keystrokes) * 1000 : 0),
                    width: .fixed(12))
                .foregroundStyle(by: .value("Series", state.text("Corrections per 1,000 keys")))
                .opacity(0.55)
        }
        .chartForegroundStyleScale(domain: [state.text("Speed (chars/min)"), state.text("Corrections per 1,000 keys")],
                                   range: [Theme.Palette.accent, Theme.Palette.secondary])
        .chartXScale(domain: -0.5...23.5)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                AxisValueLabel { Text(verbatim: "\(value.as(Int.self) ?? 0):00") }
            }
        }
        .frame(height: 190)
        .emptyState(hours.isEmpty, "Not enough typing yet")
    }
}
