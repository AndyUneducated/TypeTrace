import Foundation
import GRDB

/// Read-side queries behind the analysis pages. Everything is aggregation over
/// `minute_stat`; "local" always means the UTC offset stored with each row, so
/// history stays put when the user travels.
public struct Bucket: Sendable, Equatable, Identifiable {
    public var index: Int
    public var keystrokes = 0
    public var chars = CharCounts()
    public var estimatedChars = 0
    public var backspaces = 0
    public var deletedChars = 0
    public var activeMs = 0

    public var id: Int { index }
    public var netChars: Int { max(0, chars.total - deletedChars) }

    public init(index: Int) { self.index = index }
}

public struct AppTotal: Sendable, Equatable, Identifiable {
    public var bundleID: String
    public var name: String
    public var category: AppCategory
    public var keystrokes = 0
    public var chars = 0
    public var backspaces = 0
    public var activeMs = 0

    public var id: String { bundleID }
    public var displayName: String { name.isEmpty ? bundleID : name }
}

public enum AppCategory: String, Sendable, CaseIterable, Codable {
    case code, docs, chat, browser, other

    /// Best guess for apps the user has not categorised.
    public static func guess(bundleID: String) -> AppCategory {
        let id = bundleID.lowercased()
        func has(_ parts: [String]) -> Bool { parts.contains { id.contains($0) } }
        if has(["xcode", "vscode", "jetbrains", "terminal", "iterm", "sublime", "cursor", "zed", "warp",
                "ghostty", "kitty", "alacritty", "wezterm", "nova", "fleet", "android.studio"]) { return .code }
        if has(["wechat", "xinwechat", "slack", "lark", "feishu", "dingtalk", "telegram", "discord", "whatsapp",
                "messages", "mobilesms", "teams", "qq", "mail", "outlook", "spark", "zoom", "ichat"]) { return .chat }
        if has(["safari", "chrome", "firefox", "edge", "arc", "browser", "opera", "brave", "vivaldi"]) { return .browser }
        if has(["notes", "pages", "word", "notion", "obsidian", "bear", "ulysses", "typora", "textedit", "keynote",
                "numbers", "excel", "powerpoint", "craft", "logseq", "evernote", "wps", "docs", "scrivener"]) { return .docs }
        return .other
    }
}

extension Store {
    private static let bucketColumns = """
        COALESCE(SUM(keystrokes),0) k, COALESCE(SUM(han),0) han, COALESCE(SUM(latin),0) latin,
        COALESCE(SUM(digit),0) digit, COALESCE(SUM(other),0) other, COALESCE(SUM(estimated_chars),0) est,
        COALESCE(SUM(backspaces),0) bs, COALESCE(SUM(deleted_chars),0) del, COALESCE(SUM(active_ms),0) active
        """

    private static func bucket(_ row: Row) -> Bucket {
        var b = Bucket(index: row["idx"])
        b.keystrokes = row["k"]
        b.chars = CharCounts(han: row["han"], latin: row["latin"], digit: row["digit"], other: row["other"])
        b.estimatedChars = row["est"]
        b.backspaces = row["bs"]
        b.deletedChars = row["del"]
        b.activeMs = row["active"]
        return b
    }

    /// Fixed-width buckets counted from `from` (bucket 0 starts at `from`).
    /// Only non-empty buckets are returned.
    public func buckets(from: TimeInterval, to: TimeInterval, seconds: Int) throws -> [Bucket] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        let width = max(1, seconds / 60)
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT (minute - ?) / ? AS idx, \(Store.bucketColumns)
            FROM minute_stat WHERE minute >= ? AND minute < ? GROUP BY idx ORDER BY idx
            """, arguments: [fromMinute, width, fromMinute, toMinute]).map(Store.bucket)
        }
    }

    /// One bucket per local calendar day; `index` is the day number since 1970
    /// in local time (see `Store.localDayNumber`).
    public func days(from: TimeInterval, to: TimeInterval) throws -> [Bucket] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT (minute * 60 + utc_offset) / 86400 AS idx, \(Store.bucketColumns)
            FROM minute_stat WHERE minute >= ? AND minute < ? GROUP BY idx ORDER BY idx
            """, arguments: [fromMinute, toMinute]).map(Store.bucket)
        }
    }

    /// One bucket per local calendar day for an inclusive range of local day
    /// numbers. Rows are picked by the offset they were recorded under, so the
    /// result agrees with the days a chart draws even after a time-zone change.
    public func days(firstDay: Int, lastDay: Int) throws -> [Bucket] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT (minute * 60 + utc_offset) / 86400 AS idx, \(Store.bucketColumns)
            FROM minute_stat WHERE minute >= ? AND minute < ? AND idx >= ? AND idx <= ? GROUP BY idx ORDER BY idx
            """, arguments: [(firstDay - 1) * 1440, (lastDay + 2) * 1440, firstDay, lastDay]).map(Store.bucket)
        }
    }

    /// Wall-clock hours (0–23) of one local day. Correct on 23- and 25-hour days.
    public func hours(ofDay day: Int) throws -> [Bucket] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT ((minute * 60 + utc_offset) % 86400) / 3600 AS idx, \(Store.bucketColumns)
            FROM minute_stat WHERE minute >= ? AND minute < ? AND (minute * 60 + utc_offset) / 86400 = ?
            GROUP BY idx ORDER BY idx
            """, arguments: [(day - 1) * 1440, (day + 2) * 1440, day]).map(Store.bucket)
        }
    }

    /// Hour of the local day (0–23) across the whole range: when in the day typing happens.
    public func hoursOfDay(from: TimeInterval, to: TimeInterval) throws -> [Bucket] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT ((minute * 60 + utc_offset) % 86400) / 3600 AS idx, \(Store.bucketColumns)
            FROM minute_stat WHERE minute >= ? AND minute < ? GROUP BY idx ORDER BY idx
            """, arguments: [fromMinute, toMinute]).map(Store.bucket)
        }
    }

    public static func localDayNumber(time: TimeInterval, offset: Int) -> Int {
        Int(((time + Double(offset)) / 86400).rounded(.down))
    }

    /// Per-app totals, largest first.
    public func apps(from: TimeInterval, to: TimeInterval) throws -> [AppTotal] {
        let fromMinute = Int((from / 60).rounded(.down)), toMinute = Int((to / 60).rounded(.up))
        return try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT m.bundle_id, COALESCE(a.name, '') name, COALESCE(a.category, 'other') category,
                   COALESCE(a.user_set, 0) user_set,
                   SUM(keystrokes) k, SUM(han + latin + digit + other) chars, SUM(backspaces) bs, SUM(active_ms) active
            FROM minute_stat m LEFT JOIN app a ON a.bundle_id = m.bundle_id
            WHERE minute >= ? AND minute < ? GROUP BY m.bundle_id ORDER BY chars DESC, k DESC
            """, arguments: [fromMinute, toMinute]).map { row in
                let bundleID: String = row["bundle_id"]
                let userSet: Bool = row["user_set"]
                let stored = AppCategory(rawValue: row["category"]) ?? .other
                return AppTotal(bundleID: bundleID, name: row["name"],
                                category: userSet ? stored : AppCategory.guess(bundleID: bundleID),
                                keystrokes: row["k"], chars: row["chars"], backspaces: row["bs"], activeMs: row["active"])
            }
        }
    }

    /// Remembers an app's display name (learned from the running application).
    public func setAppName(bundleID: String, name: String) throws {
        try db.write { db in
            try db.execute(sql: """
            INSERT INTO app (bundle_id, name) VALUES (?, ?)
            ON CONFLICT (bundle_id) DO UPDATE SET name = excluded.name
            """, arguments: [bundleID, name])
        }
    }

    public func setAppCategory(bundleID: String, category: AppCategory) throws {
        try db.write { db in
            try db.execute(sql: """
            INSERT INTO app (bundle_id, category, user_set) VALUES (?, ?, 1)
            ON CONFLICT (bundle_id) DO UPDATE SET category = excluded.category, user_set = 1
            """, arguments: [bundleID, category.rawValue])
        }
    }
}
