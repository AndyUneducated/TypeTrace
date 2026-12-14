import Foundation

/// Shared number and time formatting, so every page reads the same way.
enum Format {
    static func number(_ value: Int, locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }

    /// "2h 14m" / "2小时14分钟"; under a minute shows seconds.
    static func duration(ms: Int, locale: Locale) -> String {
        let seconds = ms / 1000
        if seconds < 60 {
            return Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .narrow).locale(locale))
        }
        return Duration.seconds(seconds - seconds % 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2).locale(locale))
    }

    static func clock(_ time: TimeInterval, locale: Locale) -> String {
        Date(timeIntervalSince1970: time).formatted(.dateTime.hour().minute().locale(locale))
    }

    static func percent(_ fraction: Double, locale: Locale) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// Characters per active minute.
    static func speed(chars: Int, activeMs: Int) -> Int {
        activeMs >= 5000 ? Int((Double(chars) / (Double(activeMs) / 60000)).rounded()) : 0
    }
}
