import Foundation
import GRDB

/// The SQLite database. Stats tables hold counters only; typed text is stored
/// as ciphertext. All writes are additive upserts, so batches can be replayed.
public final class Store: Sendable {
    public let deviceID: String
    let db: DatabaseQueue
    private let offsetProvider: @Sendable (Date) -> Int

    /// - Parameters:
    ///   - path: database file, or nil for an in-memory database (tests, demo).
    ///   - deviceID: per-install identifier; kept outside the database.
    ///   - utcOffset: seconds east of UTC for a given moment.
    public init(path: String?, deviceID: String,
                utcOffset: @escaping @Sendable (Date) -> Int = { TimeZone.current.secondsFromGMT(for: $0) }) throws {
        self.deviceID = deviceID
        self.offsetProvider = utcOffset
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        if let path {
            db = try DatabaseQueue(path: path, configuration: config)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } else {
            db = try DatabaseQueue(configuration: config)
        }
        try Store.migrator.migrate(db)
    }

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
            CREATE TABLE device (
                id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', first_seen REAL NOT NULL
            );
            CREATE TABLE app (
                bundle_id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '',
                category TEXT NOT NULL DEFAULT 'other', user_set INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE minute_stat (
                device_id TEXT NOT NULL, minute INTEGER NOT NULL, bundle_id TEXT NOT NULL,
                input_source TEXT NOT NULL, utc_offset INTEGER NOT NULL DEFAULT 0,
                keystrokes INTEGER NOT NULL DEFAULT 0,
                han INTEGER NOT NULL DEFAULT 0, latin INTEGER NOT NULL DEFAULT 0,
                digit INTEGER NOT NULL DEFAULT 0, other INTEGER NOT NULL DEFAULT 0,
                estimated_chars INTEGER NOT NULL DEFAULT 0, inserted_chars INTEGER NOT NULL DEFAULT 0,
                pasted_chars INTEGER NOT NULL DEFAULT 0, backspaces INTEGER NOT NULL DEFAULT 0,
                composition_backspaces INTEGER NOT NULL DEFAULT 0, deleted_chars INTEGER NOT NULL DEFAULT 0,
                pastes INTEGER NOT NULL DEFAULT 0, copies INTEGER NOT NULL DEFAULT 0,
                cuts INTEGER NOT NULL DEFAULT 0, undos INTEGER NOT NULL DEFAULT 0,
                active_ms INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (device_id, minute, bundle_id, input_source)
            ) WITHOUT ROWID;
            CREATE TABLE key_stat (
                device_id TEXT NOT NULL, day TEXT NOT NULL, key_code INTEGER NOT NULL,
                presses INTEGER NOT NULL DEFAULT 0, followed_by_backspace INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (device_id, day, key_code)
            ) WITHOUT ROWID;
            CREATE TABLE session (
                id TEXT PRIMARY KEY, device_id TEXT NOT NULL, bundle_id TEXT NOT NULL,
                start REAL NOT NULL, end REAL NOT NULL, utc_offset INTEGER NOT NULL DEFAULT 0,
                keystrokes INTEGER NOT NULL DEFAULT 0, chars INTEGER NOT NULL DEFAULT 0,
                backspaces INTEGER NOT NULL DEFAULT 0, peak_kpm INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX session_start ON session (start);
            CREATE TABLE content_segment (
                session_id TEXT PRIMARY KEY, device_id TEXT NOT NULL, bundle_id TEXT NOT NULL,
                start REAL NOT NULL, end REAL NOT NULL, char_count INTEGER NOT NULL DEFAULT 0,
                inserted BLOB NOT NULL, deleted BLOB NOT NULL
            );
            CREATE INDEX content_start ON content_segment (start);
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            """)
        }
        return m
    }

    /// Quotes a CSV field and defuses values a spreadsheet would run as a formula.
    static func csvField(_ value: String) -> String {
        var v = value
        if let first = v.first, "=+-@\t\r".contains(first) { v = "'" + v }
        guard v.contains(where: { ",\"\n\r".contains($0) }) else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Local calendar day ("2026-12-13") for a moment, using the offset in effect then.
    func localDay(_ time: TimeInterval) -> String {
        Store.dayString(time: time, offset: offsetProvider(Date(timeIntervalSince1970: time)))
    }

    public static func dayString(time: TimeInterval, offset: Int) -> String {
        let days = Int(((time + Double(offset)) / 86400).rounded(.down))
        // Civil-from-days (Howard Hinnant), avoids Calendar and time zone lookups.
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    // MARK: Writing

    /// Adds a batch. Text is stored only when a cipher is supplied.
    public func apply(_ batch: Batch, cipher: ContentCipher? = nil) throws {
        guard !batch.isEmpty else { return }
        let device = deviceID
        try db.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO device (id, first_seen) VALUES (?, ?)",
                           arguments: [device, Date().timeIntervalSince1970])
            for s in batch.stats {
                let offset = offsetProvider(Date(timeIntervalSince1970: s.time))
                let minute = Int((s.time / 60).rounded(.down))
                try db.execute(sql: """
                INSERT OR IGNORE INTO minute_stat (device_id, minute, bundle_id, input_source, utc_offset)
                VALUES (?, ?, ?, ?, ?)
                """, arguments: [device, minute, s.bundleID, s.inputSourceID, offset])
                // Character counts can carry small negative corrections (inline pinyin
                // first counted as Latin); a row never goes below zero.
                try db.execute(sql: """
                UPDATE minute_stat SET
                    keystrokes = keystrokes + ?,
                    han = MAX(0, han + ?), latin = MAX(0, latin + ?),
                    digit = MAX(0, digit + ?), other = MAX(0, other + ?),
                    estimated_chars = estimated_chars + ?, inserted_chars = inserted_chars + ?,
                    pasted_chars = pasted_chars + ?, backspaces = backspaces + ?,
                    composition_backspaces = composition_backspaces + ?, deleted_chars = deleted_chars + ?,
                    pastes = pastes + ?, copies = copies + ?, cuts = cuts + ?, undos = undos + ?,
                    active_ms = active_ms + ?
                WHERE device_id = ? AND minute = ? AND bundle_id = ? AND input_source = ?
                """, arguments: [
                    s.keystrokes, s.chars.han, s.chars.latin, s.chars.digit, s.chars.other,
                    s.estimatedChars, s.insertedChars, s.pastedChars, s.backspaces,
                    s.compositionBackspaces, s.deletedChars, s.pastes, s.copies, s.cuts, s.undos, s.activeMs,
                    device, minute, s.bundleID, s.inputSourceID,
                ])
                try db.execute(sql: "INSERT OR IGNORE INTO app (bundle_id) VALUES (?)", arguments: [s.bundleID])
            }
            for k in batch.keys {
                try db.execute(sql: """
                INSERT INTO key_stat (device_id, day, key_code, presses, followed_by_backspace)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (device_id, day, key_code) DO UPDATE SET
                    presses = presses + excluded.presses,
                    followed_by_backspace = followed_by_backspace + excluded.followed_by_backspace
                """, arguments: [device, localDay(k.time), Int(k.keyCode), k.presses, k.followedByBackspace])
            }
            // Text from before an explicit erase must never be written back, even by
            // a session that was still open when the user erased.
            let erasedBefore = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                                   arguments: [Store.erasedBeforeKey]).flatMap(Double.init) ?? 0
            for s in batch.sessions {
                let offset = offsetProvider(Date(timeIntervalSince1970: s.start))
                try db.execute(sql: """
                INSERT INTO session (id, device_id, bundle_id, start, end, utc_offset, keystrokes, chars, backspaces, peak_kpm)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET end = excluded.end, keystrokes = excluded.keystrokes,
                    chars = excluded.chars, backspaces = excluded.backspaces, peak_kpm = excluded.peak_kpm
                """, arguments: [s.id.uuidString, device, s.bundleID, s.start, s.end, offset,
                                 s.keystrokes, s.chars, s.backspaces, s.peakKPM])
                if let cipher, s.hasContent, s.start >= erasedBefore {
                    let deleted = String(decoding: try JSONEncoder().encode(s.deleted), as: UTF8.self)
                    try db.execute(sql: """
                    INSERT INTO content_segment (session_id, device_id, bundle_id, start, end, char_count, inserted, deleted)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (session_id) DO UPDATE SET end = excluded.end, char_count = excluded.char_count,
                        inserted = excluded.inserted, deleted = excluded.deleted
                    """, arguments: [s.id.uuidString, device, s.bundleID, s.start, s.end,
                                     CharCounts(counting: s.inserted).total,
                                     try cipher.seal(s.inserted), try cipher.seal(deleted)])
                }
            }
        }
    }

    // MARK: Reading

    /// Summed counters over a time range (seconds since 1970, end exclusive).
    public struct Totals: Sendable, Equatable {
        public var keystrokes = 0
        public var chars = CharCounts()
        public var estimatedChars = 0
        public var insertedChars = 0
        public var pastedChars = 0
        public var backspaces = 0
        public var compositionBackspaces = 0
        public var deletedChars = 0
        public var pastes = 0
        public var copies = 0
        public var cuts = 0
        public var undos = 0
        public var activeMs = 0
        public var firstKey: TimeInterval?
        public var lastKey: TimeInterval?

        public init() {}

        /// Characters typed minus characters deleted.
        public var netChars: Int { max(0, chars.total - deletedChars) }
    }

    public func totals(from: TimeInterval, to: TimeInterval, allDevices: Bool = true) throws -> Totals {
        try db.read { db in
            let row = try Row.fetchOne(db, sql: """
            SELECT COALESCE(SUM(keystrokes),0) k, COALESCE(SUM(han),0) han, COALESCE(SUM(latin),0) latin,
                   COALESCE(SUM(digit),0) digit, COALESCE(SUM(other),0) other,
                   COALESCE(SUM(estimated_chars),0) est, COALESCE(SUM(inserted_chars),0) ins,
                   COALESCE(SUM(pasted_chars),0) pasted, COALESCE(SUM(backspaces),0) bs,
                   COALESCE(SUM(composition_backspaces),0) cbs, COALESCE(SUM(deleted_chars),0) del,
                   COALESCE(SUM(pastes),0) pastes, COALESCE(SUM(copies),0) copies, COALESCE(SUM(cuts),0) cuts,
                   COALESCE(SUM(undos),0) undos, COALESCE(SUM(active_ms),0) active,
                   MIN(minute) first, MAX(minute) last
            FROM minute_stat WHERE minute >= ? AND minute < ? AND (? OR device_id = ?)
            """, arguments: [Int((from / 60).rounded(.down)), Int((to / 60).rounded(.up)), allDevices, deviceID])!
            var t = Totals()
            t.keystrokes = row["k"]
            t.chars = CharCounts(han: row["han"], latin: row["latin"], digit: row["digit"], other: row["other"])
            t.estimatedChars = row["est"]
            t.insertedChars = row["ins"]
            t.pastedChars = row["pasted"]
            t.backspaces = row["bs"]
            t.compositionBackspaces = row["cbs"]
            t.deletedChars = row["del"]
            t.pastes = row["pastes"]
            t.copies = row["copies"]
            t.cuts = row["cuts"]
            t.undos = row["undos"]
            t.activeMs = row["active"]
            if let first: Int = row["first"] { t.firstKey = Double(first) * 60 }
            if let last: Int = row["last"] { t.lastKey = Double(last) * 60 + 60 }
            return t
        }
    }

    public struct StoredContent: Sendable, Equatable, Identifiable {
        public var id: String
        public var bundleID: String
        public var start: TimeInterval
        public var end: TimeInterval
        public var inserted: String
        public var deleted: [String]
    }

    /// Decrypts the text segments in a time range, oldest first.
    public func content(from: TimeInterval, to: TimeInterval, cipher: ContentCipher) throws -> [StoredContent] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
            SELECT session_id, bundle_id, start, end, inserted, deleted FROM content_segment
            WHERE start >= ? AND start < ? ORDER BY start
            """, arguments: [from, to]).map { row in
                let deletedJSON = try cipher.open(row["deleted"])
                return StoredContent(id: row["session_id"], bundleID: row["bundle_id"], start: row["start"],
                                     end: row["end"], inserted: try cipher.open(row["inserted"]),
                                     deleted: (try? JSONDecoder().decode([String].self, from: Data(deletedJSON.utf8))) ?? [])
            }
        }
    }
}
