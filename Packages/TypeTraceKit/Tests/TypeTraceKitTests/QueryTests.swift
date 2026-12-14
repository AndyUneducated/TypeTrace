import Foundation
import Testing
@testable import TypeTraceKit

@Suite struct QueryTests {
    /// 2026-12-14 00:00 at UTC+8.
    static let dayStart: TimeInterval = 1_797_177_600

    func seeded() throws -> Store {
        let store = try Store(path: nil, deviceID: "d", utcOffset: { _ in 8 * 3600 })
        func delta(_ offset: TimeInterval, _ bundle: String, latin: Int, han: Int = 0) -> StatDelta {
            var d = StatDelta(time: QueryTests.dayStart + offset, bundleID: bundle, inputSourceID: "s")
            d.keystrokes = latin + han * 3
            d.chars = CharCounts(han: han, latin: latin)
            d.activeMs = 1000
            return d
        }
        try store.apply(Batch(stats: [
            delta(9 * 3600 + 60, "com.apple.dt.Xcode", latin: 100),
            delta(9 * 3600 + 1800, "com.tencent.xinWeChat", latin: 0, han: 40),
            delta(14 * 3600, "com.apple.dt.Xcode", latin: 50),
            delta(-3600, "com.apple.Notes", latin: 7),   // yesterday, 23:00
        ]))
        return store
    }

    @Test func hourlyBuckets() throws {
        let store = try seeded()
        let hours = try store.buckets(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400, seconds: 3600)
        #expect(hours.map(\.index) == [9, 14])
        #expect(hours[0].chars == CharCounts(han: 40, latin: 100))
    }

    @Test func daysFollowLocalTime() throws {
        let store = try seeded()
        let days = try store.days(from: QueryTests.dayStart - 86400, to: QueryTests.dayStart + 86400)
        #expect(days.count == 2)
        #expect(days.map(\.chars.total) == [7, 190])
        #expect(days[1].index == Store.localDayNumber(time: QueryTests.dayStart, offset: 8 * 3600))
    }

    @Test func dayAndHourQueriesByStoredOffset() throws {
        let store = try seeded()
        let today = Store.localDayNumber(time: QueryTests.dayStart, offset: 8 * 3600)
        #expect(try store.hours(ofDay: today).map(\.index) == [9, 14])
        #expect(try store.hours(ofDay: today - 1).map(\.index) == [23])
        #expect(try store.days(firstDay: today - 1, lastDay: today).map(\.chars.total) == [7, 190])
        #expect(try store.days(firstDay: today, lastDay: today).count == 1)
    }

    @Test func hoursOfDayAcrossRange() throws {
        let store = try seeded()
        let hours = try store.hoursOfDay(from: QueryTests.dayStart - 86400, to: QueryTests.dayStart + 86400)
        #expect(hours.map(\.index) == [9, 14, 23])
    }

    @Test func appsAreRankedAndCategorised() throws {
        let store = try seeded()
        try store.setAppName(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        var apps = try store.apps(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400)
        #expect(apps.map(\.displayName) == ["Xcode", "com.tencent.xinWeChat"])
        #expect(apps.map(\.category) == [.code, .chat])
        try store.setAppCategory(bundleID: "com.apple.dt.Xcode", category: .docs)
        apps = try store.apps(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400)
        #expect(apps[0].category == .docs && apps[0].name == "Xcode")
    }
}

@Suite struct DemoDataTests {
    @Test func seedingIsDeterministicAndPlausible() throws {
        let now = Date(timeIntervalSince1970: QueryTests.dayStart + 17 * 3600)
        func total() throws -> Store.Totals {
            let store = try Store(path: nil, deviceID: "demo", utcOffset: { _ in 8 * 3600 })
            try DemoData.seed(store, days: 30, now: now, utcOffset: 8 * 3600)
            return try store.totals(from: 0, to: now.timeIntervalSince1970 + 86400)
        }
        let a = try total(), b = try total()
        #expect(a == b)
        #expect(a.chars.total > 50_000 && a.chars.han > 0)
        #expect(a.lastKey! <= now.timeIntervalSince1970 + 120)
    }
}

@Suite struct WorkloadQueryTests {
    @Test func dayBoundsAndWeekday() throws {
        let store = try QueryTests().seeded()
        let bounds = try store.dayBounds(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400)
        #expect(bounds.count == 1)
        #expect(bounds[0].firstSecond == 9 * 3600 + 60)
        #expect(bounds[0].lastSecond == 14 * 3600 + 60)
        // 2026-12-14 is a Monday.
        #expect(bounds[0].weekday == 1)
        #expect(Store.weekday(ofDayNumber: 0) == 4)
    }

    @Test func keyTotalsAndInputSources() throws {
        let store = try QueryTests().seeded()
        try store.apply(Batch(keys: [
            KeyStatDelta(time: QueryTests.dayStart + 100, keyCode: 14, presses: 10, followedByBackspace: 2),
            KeyStatDelta(time: QueryTests.dayStart + 200, keyCode: 14, presses: 10, followedByBackspace: 0),
            KeyStatDelta(time: QueryTests.dayStart + 200, keyCode: 0, presses: 5, followedByBackspace: 0),
        ]))
        let keys = try store.keyTotals(fromDay: "2026-12-14", toDay: "2026-12-14")
        #expect(keys.map(\.keyCode) == [14, 0])
        #expect(keys[0].presses == 20 && keys[0].correctionRate == 0.1)
        #expect(try store.keyTotals(fromDay: "2026-12-15", toDay: "2026-12-16").isEmpty)
        let sources = try store.inputSources(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400)
        #expect(sources.map(\.chars) == [190])
        #expect(try store.earliestTime() == QueryTests.dayStart - 3600)
    }

    @Test func sessionsAndBreaks() throws {
        let store = try QueryTests().seeded()
        func session(_ start: TimeInterval, _ length: TimeInterval) -> SessionRecord {
            var s = SessionRecord(id: UUID(), bundleID: "a", start: QueryTests.dayStart + start, end: QueryTests.dayStart + start + length)
            s.chars = 100
            return s
        }
        try store.apply(Batch(sessions: [session(9 * 3600, 600), session(9 * 3600 + 700, 60),
                                         session(10 * 3600, 300), session(20 * 3600, 60)]))
        let sessions = try store.sessions(from: QueryTests.dayStart, to: QueryTests.dayStart + 86400)
        #expect(sessions.count == 4 && sessions[0].duration == 600)
        let breaks = Store.breaks(in: sessions)
        // 100 s gap is too short, the evening gap is too long: one real break.
        #expect(breaks.count == 1 && breaks.longestSeconds == 3600 - 760)
    }

    @Test func percentileNeedsHistory() {
        #expect(Percentile.rank(of: 5, in: [1, 2]) == nil)
        #expect(Percentile.rank(of: 50, in: [10, 20, 30, 40, 60]) == 0.8)
    }
}
