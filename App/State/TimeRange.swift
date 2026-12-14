import Foundation
import TypeTraceKit

enum RangeUnit: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: String { rawValue }

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    /// The size of one bar when this range is charted.
    var bucket: Calendar.Component {
        switch self {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        }
    }

    /// What tapping a bar opens.
    var finer: RangeUnit? {
        switch self {
        case .year: .month
        case .month, .week: .day
        case .day: nil
        }
    }
}

/// The period every analysis page is looking at. Shared across pages.
struct TimeRange: Equatable {
    var unit: RangeUnit = .week
    var anchor = Date()

    var interval: DateInterval {
        Calendar.current.dateInterval(of: unit.component, for: anchor) ?? DateInterval(start: anchor, duration: 86400)
    }

    var from: TimeInterval { interval.start.timeIntervalSince1970 }
    var to: TimeInterval { interval.end.timeIntervalSince1970 }
    var isCurrent: Bool { interval.contains(Date()) }

    func shifted(by amount: Int) -> TimeRange {
        TimeRange(unit: unit, anchor: Calendar.current.date(byAdding: unit.component, value: amount, to: interval.start) ?? anchor)
    }

    var previous: TimeRange { shifted(by: -1) }

    func title(locale: Locale) -> String {
        let start = interval.start
        switch unit {
        case .day:
            return start.formatted(.dateTime.weekday(.wide).month().day().year().locale(locale))
        case .week:
            let end = interval.end.addingTimeInterval(-1)
            return "\(start.formatted(.dateTime.month().day().locale(locale))) – \(end.formatted(.dateTime.month().day().year().locale(locale)))"
        case .month:
            return start.formatted(.dateTime.month(.wide).year().locale(locale))
        case .year:
            return start.formatted(.dateTime.year().locale(locale))
        }
    }

    /// Number of calendar days covered so far (not counting the future).
    var elapsedDays: Int {
        let end = min(interval.end, Date())
        return max(1, Calendar.current.dateComponents([.day], from: interval.start, to: end.addingTimeInterval(86399)).day ?? 1)
    }
}

/// One bar of a chart: a calendar bucket with its totals.
struct SeriesPoint: Identifiable {
    var date: Date
    var bucket: Bucket
    var id: Date { date }
}

enum Series {
    static func dayNumber(_ date: Date) -> Int {
        Store.localDayNumber(time: date.timeIntervalSince1970 + 43200,
                             offset: TimeZone.current.secondsFromGMT(for: date))
    }

    /// Dense series for a range: every hour, day or month appears, empty or not.
    static func load(_ store: Store, range: TimeRange) -> [SeriesPoint] {
        let calendar = Calendar.current
        let interval = range.interval
        switch range.unit {
        case .day:
            let sparse = (try? store.hours(ofDay: dayNumber(interval.start))) ?? []
            return (0..<24).map { hour in
                SeriesPoint(date: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: interval.start)
                                ?? interval.start.addingTimeInterval(Double(hour) * 3600),
                            bucket: sparse.first { $0.index == hour } ?? Bucket(index: hour))
            }
        case .week, .month:
            let lastDate = interval.end.addingTimeInterval(-43200)
            let fetched = (try? store.days(firstDay: dayNumber(interval.start), lastDay: dayNumber(lastDate))) ?? []
            let days = Dictionary(uniqueKeysWithValues: fetched.map { ($0.index, $0) })
            var points: [SeriesPoint] = []
            var date = interval.start
            while date < interval.end {
                let number = dayNumber(date)
                points.append(SeriesPoint(date: date, bucket: days[number] ?? Bucket(index: number)))
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? interval.end
            }
            return points
        case .year:
            let lastDate = interval.end.addingTimeInterval(-43200)
            let days = (try? store.days(firstDay: dayNumber(interval.start), lastDay: dayNumber(lastDate))) ?? []
            var points: [SeriesPoint] = []
            var month = interval.start
            while month < interval.end {
                let next = calendar.date(byAdding: .month, value: 1, to: month) ?? interval.end
                let first = dayNumber(month), last = dayNumber(next.addingTimeInterval(-86400))
                var sum = Bucket(index: first)
                for d in days where d.index >= first && d.index <= last {
                    sum.keystrokes += d.keystrokes
                    sum.chars += d.chars
                    sum.estimatedChars += d.estimatedChars
                    sum.backspaces += d.backspaces
                    sum.deletedChars += d.deletedChars
                    sum.activeMs += d.activeMs
                }
                points.append(SeriesPoint(date: month, bucket: sum))
                month = next
            }
            return points
        }
    }
}
