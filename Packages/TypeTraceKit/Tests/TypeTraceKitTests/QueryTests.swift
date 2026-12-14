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
