import Foundation
import Testing
@testable import TypeTraceKit

@Suite struct BackupTests {
    let cipherA = ContentCipher(keyData: ContentCipher.generateKeyData())
    let cipherB = ContentCipher(keyData: ContentCipher.generateKeyData())
    static let t0: TimeInterval = 1_797_177_600

    func source() throws -> Store {
        let store = try Store(path: nil, deviceID: "mac-a", utcOffset: { _ in 8 * 3600 })
        var d = StatDelta(time: BackupTests.t0 + 100, bundleID: "com.apple.Notes", inputSourceID: "abc")
        d.keystrokes = 30
        d.chars = CharCounts(han: 4, latin: 10)
        d.activeMs = 9000
        var session = SessionRecord(id: UUID(), bundleID: "com.apple.Notes", start: BackupTests.t0 + 100, end: BackupTests.t0 + 130)
        session.chars = 14
        session.inserted = "今天写点 notes"
        session.deleted = ["x"]
        try store.apply(Batch(stats: [d], keys: [KeyStatDelta(time: BackupTests.t0 + 100, keyCode: 14, presses: 9, followedByBackspace: 1)],
                              sessions: [session]), cipher: cipherA)
        try store.setAppName(bundleID: "com.apple.Notes", name: "Notes")
        try store.setAppCategory(bundleID: "com.apple.Notes", category: .docs)
        return store
    }

    @Test func archiveRoundTripAndPasswordCheck() throws {
        let payload = try source().exportPayload(cipher: cipherA)
        let data = try BackupArchive.seal(payload, password: "correct horse", rounds: 1000)
        #expect(data.range(of: Data("notes".utf8)) == nil)
        #expect(data.range(of: Data("com.apple".utf8)) == nil)
        let opened = try BackupArchive.open(data, password: "correct horse")
        #expect(opened.texts == payload.texts && opened.rowCount == payload.rowCount)
        #expect(throws: BackupError.wrongPassword) { try BackupArchive.open(data, password: "wrong") }
        #expect(throws: BackupError.notABackup) { try BackupArchive.open(Data("hello".utf8), password: "x") }
        #expect(throws: BackupError.emptyPassword) { try BackupArchive.seal(payload, password: "") }
        var tampered = data
        tampered[tampered.count - 3] ^= 0xFF
        #expect(throws: BackupError.wrongPassword) { try BackupArchive.open(tampered, password: "correct horse") }
    }

    @Test func importIntoAnotherMacKeepsDevicesApart() throws {
        let payload = try source().exportPayload(cipher: cipherA)
        let target = try Store(path: nil, deviceID: "mac-b", utcOffset: { _ in 0 })
        var own = StatDelta(time: BackupTests.t0 + 100, bundleID: "com.apple.Notes", inputSourceID: "abc")
        own.keystrokes = 5
        own.chars = CharCounts(latin: 5)
        try target.apply(Batch(stats: [own]))

        let summary = try target.importPayload(payload, cipher: cipherB)
        #expect(summary.texts == 1 && summary.devices.sorted() == ["mac-a", "mac-b"])
        let all = try target.totals(from: 0, to: 2_000_000_000)
        #expect(all.keystrokes == 35 && all.chars == CharCounts(han: 4, latin: 15))
        #expect(try target.totals(from: 0, to: 2_000_000_000, allDevices: false).keystrokes == 5)
        // Text was re-encrypted under the target's own key, and the user's category came along.
        #expect(try target.content(from: 0, to: 2_000_000_000, cipher: cipherB).first?.inserted == "今天写点 notes")
        #expect(try target.apps(from: 0, to: 2_000_000_000).first?.category == .docs)
        #expect(target.deviceID == "mac-b")
    }

    @Test func importingTwiceOrAnOlderBackupChangesNothing() throws {
        let store = try source()
        let old = try store.exportPayload(cipher: cipherA)
        var more = StatDelta(time: BackupTests.t0 + 100, bundleID: "com.apple.Notes", inputSourceID: "abc")
        more.keystrokes = 10
        try store.apply(Batch(stats: [more]))
        let before = try store.totals(from: 0, to: 2_000_000_000)
        try store.importPayload(old, cipher: cipherA)
        try store.importPayload(old, cipher: cipherA)
        #expect(try store.totals(from: 0, to: 2_000_000_000) == before)
        #expect(before.keystrokes == 40)
        #expect(try store.textSegmentCount() == 1)
    }

    @Test func erasedTextIsNotResurrectedByImport() throws {
        let store = try source()
        let backup = try store.exportPayload(cipher: cipherA)
        #expect(try store.eraseText(before: BackupTests.t0 + 1000, permanent: true) == 1)
        let summary = try store.importPayload(backup, cipher: cipherA)
        #expect(summary.texts == 0 && summary.textsSkipped == 1)
        #expect(try store.textSegmentCount() == 0)

        // The watermark also travels with a backup made after erasing.
        let other = try source()
        try other.importPayload(try store.exportPayload(cipher: cipherA), cipher: cipherA)
        #expect(try other.textSegmentCount() == 0)
    }

    @Test func retentionPurgeDoesNotBlockLaterImports() throws {
        let store = try source()
        let backup = try store.exportPayload(cipher: cipherA)
        try store.eraseText(before: BackupTests.t0 + 1000, permanent: false)
        #expect(try store.importPayload(backup, cipher: cipherA).texts == 1)
    }

    @Test func textIsLeftOutWithoutCipher() throws {
        let store = try source()
        #expect(try store.exportPayload(cipher: nil).texts.isEmpty)
        let target = try Store(path: nil, deviceID: "mac-b")
        let summary = try target.importPayload(try store.exportPayload(cipher: cipherA), cipher: nil)
        #expect(summary.textsSkipped == 1)
        #expect(try target.textSegmentCount() == 0)
    }

    @Test func eraseEverythingAndCSV() throws {
        let store = try source()
        let csv = try store.exportCSV()
        #expect(csv.hasPrefix("time_utc,device_id,minute"))
        #expect(csv.split(separator: "\n").count == 2)
        #expect(!csv.contains("今天"))
        try store.eraseEverything()
        #expect(try store.totals(from: 0, to: 2_000_000_000).keystrokes == 0)
        #expect(try store.textSegmentCount() == 0)
        #expect(try store.textErasedBefore() > 0)
    }
}
