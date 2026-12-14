import Foundation
import GRDB

/// A JSON-friendly cell value.
public enum BackupValue: Codable, Sendable, Equatable {
    case int(Int64)
    case double(Double)
    case string(String)
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case let .int(v): try c.encode(v)
        case let .double(v): try c.encode(v)
        case let .string(v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var databaseValue: DatabaseValue {
        switch self {
        case let .int(v): v.databaseValue
        case let .double(v): v.databaseValue
        case let .string(v): v.databaseValue
        case .null: .null
        }
    }
}

/// Everything in the database, in a form that can be merged into another one.
public struct BackupPayload: Codable, Sendable {
    public struct Text: Codable, Sendable, Equatable {
        public var sessionID: String
        public var deviceID: String
        public var bundleID: String
        public var start: Double
        public var end: Double
        public var inserted: String
        public var deleted: [String]
    }

    public var format = 1
    public var exportedAt: Double
    public var sourceDeviceID: String
    /// Text recorded before this moment was erased on purpose and must not come back.
    public var textErasedBefore: Double
    public var tables: [String: [[String: BackupValue]]]
    /// Typed text in the clear. Only ever present inside an encrypted archive.
    public var texts: [Text]

    public var rowCount: Int { tables.values.reduce(0) { $0 + $1.count } }
}

public struct ImportSummary: Sendable, Equatable {
    public var rows = 0
    public var texts = 0
    public var textsSkipped = 0
    public var devices: [String] = []
}

extension Store {
    /// The tables that travel in a backup: columns, primary key, and whether the
    /// non-key columns are counters (merged by taking the larger value).
    static let backupTables: [(name: String, columns: [String], key: [String])] = [
        ("device", ["id", "name", "first_seen"], ["id"]),
        ("app", ["bundle_id", "name", "category", "user_set"], ["bundle_id"]),
        ("minute_stat", ["device_id", "minute", "bundle_id", "input_source", "utc_offset", "keystrokes", "han", "latin",
                         "digit", "other", "estimated_chars", "inserted_chars", "pasted_chars", "backspaces",
                         "composition_backspaces", "deleted_chars", "pastes", "copies", "cuts", "undos", "active_ms"],
         ["device_id", "minute", "bundle_id", "input_source"]),
        ("key_stat", ["device_id", "day", "key_code", "presses", "followed_by_backspace"], ["device_id", "day", "key_code"]),
        ("session", ["id", "device_id", "bundle_id", "start", "end", "utc_offset", "keystrokes", "chars", "backspaces",
                     "peak_kpm"], ["id"]),
    ]

    static let erasedBeforeKey = "text_erased_before"

    public func textErasedBefore() throws -> TimeInterval {
        try db.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [Store.erasedBeforeKey])
                .flatMap(Double.init) ?? 0
        }
    }

    /// Reads the whole database. Text is included only when `cipher` is given.
    public func exportPayload(cipher: ContentCipher?, now: Date = Date()) throws -> BackupPayload {
        try db.read { db in
            var tables: [String: [[String: BackupValue]]] = [:]
            for table in Store.backupTables {
                let rows = try Row.fetchAll(db, sql: "SELECT \(table.columns.map { "\"\($0)\"" }.joined(separator: ", ")) FROM \"\(table.name)\"")
                tables[table.name] = rows.map { row in
                    var out: [String: BackupValue] = [:]
                    for column in table.columns {
                        let value: DatabaseValue = row[column]
                        switch value.storage {
                        case let .int64(v): out[column] = .int(v)
                        case let .double(v): out[column] = .double(v)
                        case let .string(v): out[column] = .string(v)
                        default: out[column] = .null
                        }
                    }
                    return out
                }
            }
            var texts: [BackupPayload.Text] = []
            if let cipher {
                for row in try Row.fetchAll(db, sql: "SELECT * FROM content_segment ORDER BY start") {
                    // A segment sealed with a key that no longer exists cannot be read; leave it out
                    // rather than failing the whole backup.
                    guard let inserted = try? cipher.open(row["inserted"]),
                          let deletedJSON = try? cipher.open(row["deleted"]) else { continue }
                    texts.append(.init(sessionID: row["session_id"], deviceID: row["device_id"], bundleID: row["bundle_id"],
                                       start: row["start"], end: row["end"], inserted: inserted,
                                       deleted: (try? JSONDecoder().decode([String].self, from: Data(deletedJSON.utf8))) ?? []))
                }
            }
            let erased = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                             arguments: [Store.erasedBeforeKey]).flatMap(Double.init) ?? 0
            return BackupPayload(exportedAt: now.timeIntervalSince1970, sourceDeviceID: deviceID,
                                 textErasedBefore: erased, tables: tables, texts: texts)
        }
    }

    /// Merges a payload into this database. Counters keep the larger value, so
    /// importing the same or an older backup twice changes nothing. Text needs a
    /// cipher to be stored; text older than either erase watermark is skipped.
    @discardableResult
    public func importPayload(_ payload: BackupPayload, cipher: ContentCipher?, now: Date = Date()) throws -> ImportSummary {
        guard payload.format == 1 else { throw BackupError.unsupportedFormat(payload.format) }
        try Store.validate(payload)
        var summary = ImportSummary()
        try db.write { db in
            for table in Store.backupTables {
                guard let rows = payload.tables[table.name] else { continue }
                let columns = table.columns
                let quoted = columns.map { "\"\($0)\"" }.joined(separator: ", ")
                let placeholders = columns.map { _ in "?" }.joined(separator: ", ")
                let conflict = table.key.map { "\"\($0)\"" }.joined(separator: ", ")
                let update: String
                switch table.name {
                case "device":
                    update = "DO NOTHING"
                case "app":
                    update = """
                    DO UPDATE SET name = CASE WHEN name = '' THEN excluded.name ELSE name END,
                        category = CASE WHEN user_set = 0 AND excluded.user_set = 1 THEN excluded.category ELSE category END,
                        user_set = MAX(user_set, excluded.user_set)
                    """
                case "session":
                    update = """
                    DO UPDATE SET "end" = MAX("end", excluded."end"), keystrokes = MAX(keystrokes, excluded.keystrokes),
                        chars = MAX(chars, excluded.chars), backspaces = MAX(backspaces, excluded.backspaces),
                        peak_kpm = MAX(peak_kpm, excluded.peak_kpm)
                    """
                default:
                    let counters = columns.filter { !table.key.contains($0) && $0 != "utc_offset" }
                    update = "DO UPDATE SET " + counters.map { "\"\($0)\" = MAX(\"\($0)\", excluded.\"\($0)\")" }.joined(separator: ", ")
                }
                let statement = try db.makeStatement(sql: """
                INSERT INTO "\(table.name)" (\(quoted)) VALUES (\(placeholders)) ON CONFLICT (\(conflict)) \(update)
                """)
                for row in rows {
                    let values = columns.map { row[$0]?.databaseValue ?? .null }
                    guard !table.key.contains(where: { row[$0] == nil || row[$0] == .null }) else { continue }
                    try statement.execute(arguments: StatementArguments(values))
                    summary.rows += 1
                }
            }

            let local = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                            arguments: [Store.erasedBeforeKey]).flatMap(Double.init) ?? 0
            // A watermark in the future would silently block all text; cap it at a day ahead.
            let imported = min(max(0, payload.textErasedBefore), now.timeIntervalSince1970 + 86400)
            let watermark = max(local, imported)
            if watermark > local {
                try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                               arguments: [Store.erasedBeforeKey, String(watermark)])
                try db.execute(sql: "DELETE FROM content_segment WHERE start < ?", arguments: [watermark])
            }
            for text in payload.texts {
                guard let cipher, text.start >= watermark else {
                    summary.textsSkipped += 1
                    continue
                }
                let deleted = String(decoding: try JSONEncoder().encode(text.deleted), as: UTF8.self)
                try db.execute(sql: """
                INSERT INTO content_segment (session_id, device_id, bundle_id, start, end, char_count, inserted, deleted)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (session_id) DO UPDATE SET end = excluded.end, char_count = excluded.char_count,
                    inserted = excluded.inserted, deleted = excluded.deleted
                WHERE excluded.char_count >= content_segment.char_count
                """, arguments: [text.sessionID, text.deviceID, text.bundleID, text.start, text.end,
                                 CharCounts(counting: text.inserted).total, try cipher.seal(text.inserted),
                                 try cipher.seal(deleted)])
                summary.texts += 1
            }
            summary.devices = try String.fetchAll(db, sql: "SELECT id FROM device ORDER BY first_seen")
        }
        return summary
    }

    // MARK: Validation

    private static let textColumns: Set<String> = ["id", "name", "bundle_id", "category", "device_id", "input_source", "day"]
    private static let realColumns: Set<String> = ["start", "end", "first_seen"]
    private static let maxCounter: Int64 = 1 << 40

    /// Rejects a payload whose cells have the wrong type or absurd values, so a
    /// damaged or hostile file cannot poison the database.
    static func validate(_ payload: BackupPayload) throws {
        for table in backupTables {
            for row in payload.tables[table.name] ?? [] {
                for column in table.columns {
                    let value = row[column] ?? .null
                    if textColumns.contains(column) {
                        guard case let .string(text) = value, text.utf8.count <= 512 else { throw BackupError.invalidData }
                    } else if realColumns.contains(column) {
                        let number: Double
                        switch value {
                        case let .double(v): number = v
                        case let .int(v): number = Double(v)
                        default: throw BackupError.invalidData
                        }
                        guard number.isFinite, number >= 0, number < 1e11 else { throw BackupError.invalidData }
                    } else {
                        guard case let .int(number) = value else { throw BackupError.invalidData }
                        let range: ClosedRange<Int64> = column == "utc_offset" ? -86_400...86_400 : 0...maxCounter
                        guard range.contains(number) else { throw BackupError.invalidData }
                    }
                }
            }
        }
        for text in payload.texts {
            guard text.start.isFinite, text.end.isFinite, text.start >= 0, text.end < 1e11,
                  text.sessionID.utf8.count <= 64, text.deviceID.utf8.count <= 512, text.bundleID.utf8.count <= 512 else {
                throw BackupError.invalidData
            }
        }
    }

    // MARK: Erasing

    /// Deletes typed text recorded before `cutoff`. With `permanent`, the cutoff
    /// is remembered so a later import cannot bring that text back.
    @discardableResult
    public func eraseText(before cutoff: TimeInterval, permanent: Bool) throws -> Int {
        let deleted = try db.write { db -> Int in
            try db.execute(sql: "DELETE FROM content_segment WHERE start < ?", arguments: [cutoff])
            let count = db.changesCount
            if permanent {
                let local = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                                arguments: [Store.erasedBeforeKey]).flatMap(Double.init) ?? 0
                try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                               arguments: [Store.erasedBeforeKey, String(max(local, cutoff))])
            }
            return count
        }
        if deleted > 0 { try compact() }
        return deleted
    }

    /// Deletes everything: counters, sessions and text.
    public func eraseEverything(now: Date = Date()) throws {
        try db.write { db in
            for table in ["minute_stat", "key_stat", "session", "content_segment", "app", "device"] {
                try db.execute(sql: "DELETE FROM \"\(table)\"")
            }
            try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                           arguments: [Store.erasedBeforeKey, String(now.timeIntervalSince1970)])
        }
        try compact()
    }

    /// Rewrites the file so deleted pages do not linger on disk.
    func compact() throws {
        try db.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM")
        }
    }

    public func textSegmentCount() throws -> Int {
        try db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM content_segment") ?? 0 }
    }

    // MARK: Plain export

    /// Counters only, one row per minute, app and input source. Never contains text.
    public func exportCSV() throws -> String {
        let columns = Store.backupTables.first { $0.name == "minute_stat" }!.columns
        var lines = ["time_utc," + columns.joined(separator: ",")]
        let formatter = ISO8601DateFormatter()
        try db.read { db in
            let rows = try Row.fetchCursor(db, sql: "SELECT * FROM minute_stat ORDER BY minute, bundle_id")
            while let row = try rows.next() {
                let minute: Int = row["minute"]
                var fields = [formatter.string(from: Date(timeIntervalSince1970: Double(minute) * 60))]
                for column in columns {
                    let value: DatabaseValue = row[column]
                    switch value.storage {
                    case let .int64(v): fields.append(String(v))
                    case let .double(v): fields.append(String(v))
                    case let .string(v): fields.append(Store.csvField(v))
                    default: fields.append("")
                    }
                }
                lines.append(fields.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

public enum BackupError: Error, Equatable {
    case notABackup
    case unsupportedFormat(Int)
    case wrongPassword
    case emptyPassword
    case invalidData
    case tooLarge
}
