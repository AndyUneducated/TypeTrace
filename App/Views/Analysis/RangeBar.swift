import Charts
import SwiftUI
import TypeTraceKit

/// The one time-range control shared by every analysis page.
struct RangeBar: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale

    var body: some View {
        @Bindable var state = state
        HStack(spacing: Theme.Spacing.m) {
            Picker("", selection: $state.range.unit) {
                Text("Day").tag(RangeUnit.day)
                Text("Week").tag(RangeUnit.week)
                Text("Month").tag(RangeUnit.month)
                Text("Year").tag(RangeUnit.year)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button { state.range = state.range.shifted(by: -1) } label: { Image(systemName: "chevron.left") }
                .help("Earlier")
            Text(state.range.title(locale: locale))
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 190)
            Button { state.range = state.range.shifted(by: 1) } label: { Image(systemName: "chevron.right") }
                .disabled(state.range.isCurrent)
                .help("Later")
            Spacer()
            if !state.range.isCurrent {
                Button("Now") { state.range.anchor = Date() }
            }
        }
    }
}

extension View {
    /// Calls `action` with the bucket date under a click on a chart.
    func onChartTap(_ action: @escaping (Date) -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame else { return }
                        let x = location.x - geo[frame].origin.x
                        if let date: Date = proxy.value(atX: x) { action(date) }
                    }
            }
        }
    }
}

/// X-axis labels appropriate to a range's bucket size.
@AxisContentBuilder
func rangeAxis(unit: RangeUnit, locale: Locale) -> some AxisContent {
    switch unit {
    case .day:
        AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
            AxisValueLabel(format: .dateTime.hour().locale(locale))
        }
    case .week:
        AxisMarks(values: .stride(by: .day)) { _ in
            AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(locale), centered: true)
        }
    case .month:
        AxisMarks(values: .stride(by: .day, count: 5)) { _ in
            AxisValueLabel(format: .dateTime.day().locale(locale))
        }
    case .year:
        AxisMarks(values: .stride(by: .month)) { _ in
            AxisValueLabel(format: .dateTime.month(.narrow).locale(locale), centered: true)
        }
    }
}

extension AppCategory {
    var title: LocalizedStringKey {
        switch self {
        case .code: "Code"
        case .docs: "Writing"
        case .chat: "Chat & mail"
        case .browser: "Browser"
        case .other: "Other"
        }
    }

    var key: String {
        switch self {
        case .code: "Code"
        case .docs: "Writing"
        case .chat: "Chat & mail"
        case .browser: "Browser"
        case .other: "Other"
        }
    }

    var color: Color {
        Theme.Palette.series[AppCategory.allCases.firstIndex(of: self) ?? 0]
    }
}
