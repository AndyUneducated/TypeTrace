import Foundation

/// A run of typing in one app with no pause longer than the session gap.
public struct SessionRecord: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var bundleID: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var keystrokes = 0
    public var chars = 0
    public var backspaces = 0
    /// Highest key rate seen over any ten-second window, in keys per minute.
    public var peakKPM = 0
    /// Typed text, kept only while content recording is on.
    public var inserted = ""
    public var deleted: [String] = []

    public var hasContent: Bool { !inserted.isEmpty || !deleted.isEmpty }
}

/// Everything accumulated since the last drain, ready for the store.
public struct Batch: Sendable {
    public var stats: [StatDelta] = []
    public var keys: [KeyStatDelta] = []
    /// Closed sessions plus the still-open one (upserted by id on every drain).
    public var sessions: [SessionRecord] = []

    public var isEmpty: Bool { stats.isEmpty && keys.isEmpty && sessions.isEmpty }
}

/// Buckets engine output per minute and groups it into sessions.
/// Not thread-safe: use from the same serial queue as the engine.
public struct Aggregator: Sendable {
    public var sessionGap: TimeInterval = 30
    public var recordContent: Bool

    private struct MinuteKey: Hashable {
        var minute: Int
        var bundleID: String
        var inputSourceID: String
    }

    private struct KeyDay: Hashable {
        var bucket: Int   // minute, so the store can derive the local day
        var keyCode: UInt16
    }

    private var minutes: [MinuteKey: StatDelta] = [:]
    private var keyStats: [KeyDay: KeyStatDelta] = [:]
    private var closed: [SessionRecord] = []
    private var current: SessionRecord?
    private var currentDirty = false
    private var recentKeyTimes: [TimeInterval] = []

    public init(recordContent: Bool = false) {
        self.recordContent = recordContent
    }

    public mutating func add(_ output: EngineOutput) {
        for d in output.stats { add(d) }
        for k in output.keys {
            let key = KeyDay(bucket: Int((k.time / 60).rounded(.down)), keyCode: k.keyCode)
            var acc = keyStats[key] ?? KeyStatDelta(time: k.time, keyCode: k.keyCode)
            acc.presses += k.presses
            acc.followedByBackspace += k.followedByBackspace
            keyStats[key] = acc
        }
        guard recordContent else { return }
        for piece in output.content {
            if var s = current, s.bundleID == piece.bundleID {
                s.inserted += piece.inserted
                if !piece.deleted.isEmpty { s.deleted.append(piece.deleted) }
                current = s
                currentDirty = true
            } else if let i = lateSession(bundleID: piece.bundleID, time: piece.time) {
                closed[i].inserted += piece.inserted
                if !piece.deleted.isEmpty { closed[i].deleted.append(piece.deleted) }
            }
        }
    }

    private mutating func add(_ d: StatDelta) {
        let minute = Int((d.time / 60).rounded(.down))
        let key = MinuteKey(minute: minute, bundleID: d.bundleID, inputSourceID: d.inputSourceID)
        var acc = minutes[key] ?? StatDelta(time: Double(minute) * 60, bundleID: d.bundleID, inputSourceID: d.inputSourceID)
        acc.keystrokes += d.keystrokes
        acc.chars += d.chars
        acc.estimatedChars += d.estimatedChars
        acc.insertedChars += d.insertedChars
        acc.pastedChars += d.pastedChars
        acc.backspaces += d.backspaces
        acc.compositionBackspaces += d.compositionBackspaces
        acc.deletedChars += d.deletedChars
        acc.pastes += d.pastes
        acc.copies += d.copies
        acc.cuts += d.cuts
        acc.undos += d.undos
        acc.activeMs += d.activeMs
        minutes[key] = acc
        track(d)
    }

    private mutating func track(_ d: StatDelta) {
        if d.keystrokes > 0 {
            if let s = current, s.bundleID != d.bundleID || d.time - s.end > sessionGap {
                closeCurrent()
            }
            var s = current ?? SessionRecord(id: UUID(), bundleID: d.bundleID, start: d.time, end: d.time)
            if current == nil { recentKeyTimes = [] }
            s.end = max(s.end, d.time)
            s.keystrokes += d.keystrokes
            recentKeyTimes.append(d.time)
            recentKeyTimes.removeAll { d.time - $0 > 10 }
            s.peakKPM = max(s.peakKPM, recentKeyTimes.count * 6)
            current = s
        }
        // Character counts arrive slightly after their keys; they belong to the
        // session only if it is still the same app.
        guard var s = current, s.bundleID == d.bundleID else {
            if let i = lateSession(bundleID: d.bundleID, time: d.time) {
                closed[i].chars = max(0, closed[i].chars + d.chars.total)
                closed[i].backspaces += d.backspaces
            }
            return
        }
        s.chars = max(0, s.chars + d.chars.total)
        s.backspaces += d.backspaces
        current = s
        currentDirty = true
    }

    /// A just-closed session that a late result (stamped with its last key's
    /// time) still belongs to.
    private func lateSession(bundleID: String, time: TimeInterval) -> Int? {
        closed.lastIndex { $0.bundleID == bundleID && time >= $0.start && time <= $0.end }
    }

    private mutating func closeCurrent() {
        if let s = current { closed.append(s) }
        current = nil
        currentDirty = false
    }

    /// Puts back a batch that could not be written, so it is retried on the next drain.
    public mutating func requeue(_ batch: Batch) {
        for d in batch.stats {
            let minute = Int((d.time / 60).rounded(.down))
            let key = MinuteKey(minute: minute, bundleID: d.bundleID, inputSourceID: d.inputSourceID)
            guard var acc = minutes[key] else { minutes[key] = d; continue }
            acc.keystrokes += d.keystrokes
            acc.chars += d.chars
            acc.estimatedChars += d.estimatedChars
            acc.insertedChars += d.insertedChars
            acc.pastedChars += d.pastedChars
            acc.backspaces += d.backspaces
            acc.compositionBackspaces += d.compositionBackspaces
            acc.deletedChars += d.deletedChars
            acc.pastes += d.pastes
            acc.copies += d.copies
            acc.cuts += d.cuts
            acc.undos += d.undos
            acc.activeMs += d.activeMs
            minutes[key] = acc
        }
        for k in batch.keys {
            let key = KeyDay(bucket: Int((k.time / 60).rounded(.down)), keyCode: k.keyCode)
            var acc = keyStats[key] ?? KeyStatDelta(time: k.time, keyCode: k.keyCode)
            acc.presses += k.presses
            acc.followedByBackspace += k.followedByBackspace
            keyStats[key] = acc
        }
        for s in batch.sessions {
            if s.id == current?.id { currentDirty = true } else { closed.insert(s, at: 0) }
        }
    }

    /// Forgets all text held in memory (the user erased their text).
    public mutating func discardContent() {
        current?.inserted = ""
        current?.deleted = []
        for i in closed.indices {
            closed[i].inserted = ""
            closed[i].deleted = []
        }
    }

    /// Closes the open session if it has been idle past the gap.
    public mutating func tick(now: TimeInterval) {
        if let s = current, now - s.end > sessionGap { closeCurrent() }
    }

    /// Returns and clears everything accumulated so far. The open session is
    /// included (and stays open) so progress survives a crash.
    public mutating func drain() -> Batch {
        var batch = Batch()
        batch.stats = minutes.values.filter { !$0.isEmpty }.sorted { $0.time < $1.time }
        batch.keys = Array(keyStats.values)
        batch.sessions = closed
        if let s = current, currentDirty {
            batch.sessions.append(s)
            currentDirty = false
        }
        minutes = [:]
        keyStats = [:]
        closed = []
        return batch
    }
}
