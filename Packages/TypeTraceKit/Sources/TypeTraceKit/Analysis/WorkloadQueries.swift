import Foundation
import GRDB

public struct SessionSummary: Sendable, Equatable, Identifiable {
    public var id: String
    public var bundleID: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var keystrokes: Int
    public var chars: Int
    public var backspaces: Int
    public var peakKPM: Int

    public var duration: TimeInterval { max(0, end - start) }
}

public struct KeyTotal: Sendable, Equatable, Identifiable {
    public var keyCode: UInt16
    public var presses: Int
    public var followedByBackspace: Int

    public var id: UInt16 { keyCode }
    /// Share of presses of this key that were immediately corrected.
    public var correctionRate: Double { presses > 0 ? Double(followedByBackspace) / Double(presses) : 0 }
}

public struct InputSourceTotal: Sendable, Equatable, Identifiable {
    public var id: String
    public var chars: Int
    public var keystrokes: Int
}

/// First and last typing of one local day, as seconds after local midnight.
public struct DayBounds: Sendable, Equatable, Identifiable {
    public var day: Int
    public var firstSecond: Int
    public var lastSecond: Int
    public var activeMs: Int

    public var id: Int { day }
    /// 0 = Sunday … 6 = Saturday.
    public var weekday: Int { Store.weekday(ofDayNumber: day) }
}

/// Pauses between sessions within a day.
public struct BreakSummary: Sendable, Equatable {
    public var count = 0
    public var totalSeconds: TimeInterval = 0
    public var longestSeconds: TimeInterval = 0

    public init() {}
}

extension Store {
    /// 1970-01-01 was a Thursday.
    public static func weekday(ofDayNumber day: Int) -> Int {
        (((day + 4) % 7) + 7) % 7
    }

    public func sessions(from: TimeInterval, to: TimeInterval) throws -> [SessionSummary] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT id, bundle_id, start, end, keystrokes, chars, backspaces, peak_kpm
            FROM session WHERE start >= ? AND start < ? ORDER BY start
            """, arguments: [from, to]).map { row in
                SessionSummary(id: row["id"], bundleID: row["bundle_id"], start: row["start"], end: row["end"],
                               keystrokes: row["keystrokes"], chars: row["chars"], backspaces: row["backspaces"],
                               peakKPM: row["peak_kpm"])
            }
        }
    }

    /// Per-key totals between two local days ("2026-12-01"), inclusive.
    public func keyTotals(fromDay: String, toDay: String) throws -> [KeyTotal] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT key_code, SUM(presses) presses, SUM(followed_by_backspace) fb
            FROM key_stat WHERE day >= ? AND day <= ? GROUP BY key_code ORDER BY presses DESC
            """, arguments: [fromDay, toDay]).map { row in
                KeyTotal(keyCode: UInt16(row["key_code"] as Int), presses: row["presses"], followedByBackspace: row["fb"])
            }
        }
    }

    public func inputSources(from: TimeInterval, to: TimeInterval) throws -> [InputSourceTotal] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT input_source, SUM(han + latin + digit + other) chars, SUM(keystrokes) k
            FROM minute_stat WHERE minute >= ? AND minute < ? GROUP BY input_source ORDER BY chars DESC, k DESC
            """, arguments: [fromMinute, toMinute]).map { row in
                InputSourceTotal(id: row["input_source"], chars: row["chars"], keystrokes: row["k"])
            }
        }
    }

    public func dayBounds(from: TimeInterval, to: TimeInterval) throws -> [DayBounds] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT (minute * 60 + utc_offset) / 86400 AS day,
                   MIN((minute * 60 + utc_offset) % 86400) first,
                   MAX((minute * 60 + utc_offset) % 86400) + 60 last,
                   SUM(active_ms) active
            FROM minute_stat WHERE minute >= ? AND minute < ? AND keystrokes > 0 GROUP BY day ORDER BY day
            """, arguments: [fromMinute, toMinute]).map { row in
                DayBounds(day: row["day"], firstSecond: row["first"], lastSecond: row["last"], activeMs: row["active"])
            }
        }
    }

    /// When the earliest data was recorded, if any.
    public func earliestTime() throws -> TimeInterval? {
        try db.read { db in
            try Int.fetchOne(db, sql: "SELECT MIN(minute) FROM minute_stat").map { Double($0) * 60 }
        }
    }

    /// Pauses of at least `minimum` seconds between consecutive sessions, not
    /// counting overnight gaps (anything longer than `maximum`).
    public static func breaks(in sessions: [SessionSummary], minimum: TimeInterval = 300,
                              maximum: TimeInterval = 4 * 3600) -> BreakSummary {
        var summary = BreakSummary()
        for (a, b) in zip(sessions, sessions.dropFirst()) {
            let gap = b.start - a.end
            guard gap >= minimum, gap <= maximum else { continue }
            summary.count += 1
            summary.totalSeconds += gap
            summary.longestSeconds = max(summary.longestSeconds, gap)
        }
        return summary
    }
}

/// Where a value sits in a person's own history: the share of days it beats.
public enum Percentile {
    public static func rank(of value: Int, in history: [Int]) -> Double? {
        guard history.count >= 5 else { return nil }
        return Double(history.filter { $0 < value }.count) / Double(history.count)
    }
}
