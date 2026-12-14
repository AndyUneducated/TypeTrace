import Foundation
import Testing
@testable import TypeTraceKit

@Suite struct AggregatorTests {
    @Test func sessionsSplitOnGapAndApp() {
        var engine = CaptureEngine(preciseEnabled: false)
        var agg = Aggregator()
        var typist = Typist()
        for e in typist.letters("hello") { agg.add(engine.key(e)) }
        typist.time += 45
        for e in typist.letters("again") { agg.add(engine.key(e)) }
        typist.bundleID = "com.apple.Safari"
        for e in typist.letters("web") { agg.add(engine.key(e)) }
        agg.tick(now: typist.time + 100)
        let batch = agg.drain()
        #expect(batch.sessions.count == 3)
        #expect(batch.sessions.map(\.chars) == [5, 5, 3])
        #expect(batch.sessions.map(\.bundleID).last == "com.apple.Safari")
        #expect(batch.sessions[0].peakKPM == 30)
        #expect(agg.drain().isEmpty)
    }

    @Test func correctionOnlyBucketsSurviveDrain() {
        var agg = Aggregator()
        var d = StatDelta(time: 1_800_000_000, bundleID: "a", inputSourceID: "s")
        d.chars = CharCounts(han: 2, latin: -2)
        var out = EngineOutput()
        out.stats = [d]
        agg.add(out)
        #expect(agg.drain().stats.count == 1)
    }

    @Test func lateResultsReachTheSessionTheyBelongTo() {
        var engine = CaptureEngine()
        var agg = Aggregator(recordContent: true)
        var typist = Typist()
        agg.add(engine.focusChanged(to: field("")))
        for e in typist.letters("hi") { agg.add(engine.key(e)) }
        let late = engine.snapshot(field("hi"))
        typist.bundleID = "com.apple.Safari"
        var other = CaptureEngine(preciseEnabled: false)
        for e in typist.letters("x") { agg.add(other.key(e)) }
        agg.add(late)
        let sessions = agg.drain().sessions
        #expect(sessions.first?.chars == 2 && sessions.first?.inserted == "hi")
    }

    @Test func requeuedBatchIsDrainedAgainWithoutLoss() {
        var engine = CaptureEngine(preciseEnabled: false)
        var agg = Aggregator()
        var typist = Typist()
        for e in typist.letters("hello") { agg.add(engine.key(e)) }
        let failed = agg.drain()
        agg.requeue(failed)
        for e in typist.letters("yo") { agg.add(engine.key(e)) }
        let retry = agg.drain()
        #expect(retry.stats.reduce(0) { $0 + $1.keystrokes } == 7)
        #expect(retry.keys.reduce(0) { $0 + $1.presses } == 7)
        #expect(retry.sessions.count == 1 && retry.sessions[0].keystrokes == 7)
    }

    @Test func contentOnlyKeptWhenRecording() {
        for recording in [false, true] {
            var engine = CaptureEngine()
            var agg = Aggregator(recordContent: recording)
            var typist = Typist()
            agg.add(engine.focusChanged(to: field("")))
            for e in typist.letters("hi") { agg.add(engine.key(e)) }
            agg.add(engine.snapshot(field("hi")))
            #expect(agg.drain().sessions.first?.inserted == (recording ? "hi" : ""))
        }
    }
}

@Suite struct StoreTests {
    func makeStore() throws -> Store {
        try Store(path: nil, deviceID: "device-a", utcOffset: { _ in 8 * 3600 })
    }

    @Test func batchesAddUpAndTotalsRead() throws {
        let store = try makeStore()
        var engine = CaptureEngine(preciseEnabled: false)
        var agg = Aggregator()
        var typist = Typist()
        for e in typist.letters("hello") + [typist.backspace()] { agg.add(engine.key(e)) }
        try store.apply(agg.drain())
        for e in typist.letters("abc") { agg.add(engine.key(e)) }
        try store.apply(agg.drain())

        let t = try store.totals(from: typist.time - 3600, to: typist.time + 3600)
        #expect(t.keystrokes == 9)
        #expect(t.chars == CharCounts(latin: 8))
        #expect(t.backspaces == 1 && t.deletedChars == 1)
        #expect(t.netChars == 7)
        #expect(t.firstKey != nil)
        #expect(try store.totals(from: 0, to: 1000).keystrokes == 0)
    }

    @Test func negativeCorrectionsNeverGoBelowZero() throws {
        let store = try makeStore()
        var d = StatDelta(time: 1_800_000_000, bundleID: "a", inputSourceID: "s")
        d.chars.latin = -3
        try store.apply(Batch(stats: [d]))
        #expect(try store.totals(from: 0, to: 2_000_000_000).chars.latin == 0)
        d.chars.latin = 5
        try store.apply(Batch(stats: [d]))
        d.chars = CharCounts(han: 2, latin: -5)
        try store.apply(Batch(stats: [d]))
        #expect(try store.totals(from: 0, to: 2_000_000_000).chars == CharCounts(han: 2))
    }

    @Test func textIsEncryptedAtRestAndReadable() throws {
        let store = try makeStore()
        let cipher = ContentCipher(keyData: ContentCipher.generateKeyData())
        var session = SessionRecord(id: UUID(), bundleID: "com.apple.Notes", start: 1_800_000_000, end: 1_800_000_010)
        session.inserted = "今天天气不错"
        session.deleted = ["措"]
        try store.apply(Batch(sessions: [session]), cipher: cipher)
        session.inserted += "！"
        try store.apply(Batch(sessions: [session]), cipher: cipher)

        let rows = try store.content(from: 0, to: 2_000_000_000, cipher: cipher)
        #expect(rows.count == 1)
        #expect(rows[0].inserted == "今天天气不错！" && rows[0].deleted == ["措"])
        let raw = try store.db.read { try Data.fetchOne($0, sql: "SELECT inserted FROM content_segment")! }
        #expect(raw.range(of: Data("今天".utf8)) == nil)
    }

    @Test func textIsNotStoredWithoutCipher() throws {
        let store = try makeStore()
        var session = SessionRecord(id: UUID(), bundleID: "a", start: 1, end: 2)
        session.inserted = "private"
        try store.apply(Batch(sessions: [session]))
        let count = try store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM content_segment")! }
        #expect(count == 0)
    }

    @Test func localDayUsesOffset() {
        // 2026-12-13 23:30 UTC is already the 14th at UTC+8.
        let t: TimeInterval = 1_797_204_600
        #expect(Store.dayString(time: t, offset: 0) == "2026-12-13")
        #expect(Store.dayString(time: t, offset: 8 * 3600) == "2026-12-14")
    }
}
