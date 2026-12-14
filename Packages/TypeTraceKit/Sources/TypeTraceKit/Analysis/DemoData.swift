import Foundation

/// Deterministic sample history for demo mode and README screenshots.
public enum DemoData {
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static let apps: [(id: String, name: String, weight: Int, hanShare: Double)] = [
        ("com.apple.dt.Xcode", "Xcode", 30, 0.02),
        ("com.tencent.xinWeChat", "WeChat", 22, 0.85),
        ("com.apple.Notes", "Notes", 14, 0.7),
        ("com.google.Chrome", "Chrome", 12, 0.4),
        ("com.electron.lark", "Feishu", 12, 0.8),
        ("com.apple.Terminal", "Terminal", 6, 0.0),
        ("com.apple.mail", "Mail", 4, 0.5),
    ]

    /// Fills `store` with `days` days of plausible typing ending at `now`.
    public static func seed(_ store: Store, days: Int = 400, now: Date = Date(), utcOffset: Int? = nil) throws {
        var rng = Generator(state: 20_261_213)
        let offset = utcOffset ?? TimeZone.current.secondsFromGMT(for: now)
        let todayStart = (((now.timeIntervalSince1970 + Double(offset)) / 86400).rounded(.down)) * 86400 - Double(offset)
        let nowSeconds = now.timeIntervalSince1970
        var batch = Batch()
        for (id, name, _, _) in apps { try store.setAppName(bundleID: id, name: name) }
        let weights = apps.flatMap { app in Array(repeating: app.id, count: app.weight) }

        for dayIndex in 0..<days {
            let dayStart = todayStart - Double(dayIndex) * 86400
            let weekday = Int(((dayStart + Double(offset)) / 86400).rounded(.down) + 4) % 7   // 0 = Sunday
            // The most recent day is always a full working day, so the demo never opens on an empty page.
            let isWeekend = dayIndex > 0 && (weekday == 0 || weekday == 6)
            if isWeekend && Int.random(in: 0..<10, using: &rng) < 4 { continue }
            let intensity = (isWeekend ? 0.3 : 1.0) * Double.random(in: 0.55...1.35, using: &rng)
            let blocks = Int((isWeekend ? 10 : 34) * intensity) + 2

            for _ in 0..<blocks {
                // Working day shaped around late morning and mid afternoon, with some evenings.
                let centre = [10.3, 14.8, 16.5, 21.0][Int.random(in: 0..<(isWeekend ? 4 : 3) + (Int.random(in: 0..<8, using: &rng) == 0 ? 1 : 0), using: &rng) % 4]
                let hour = min(23.7, max(7.0, centre + Double.random(in: -1.6...1.6, using: &rng)))
                let start = dayStart + hour * 3600
                if start > nowSeconds { continue }
                let bundle = weights[Int.random(in: 0..<weights.count, using: &rng)]
                let app = apps.first { $0.id == bundle }!
                let minutes = Int.random(in: 1...6, using: &rng)
                var session = SessionRecord(id: UUID(), bundleID: bundle, start: start, end: start)
                for m in 0..<minutes {
                    let t = start + Double(m) * 60
                    if t > nowSeconds { break }
                    let typed = Int.random(in: 25...150, using: &rng)
                    let han = Int(Double(typed) * app.hanShare * Double.random(in: 0.7...1.1, using: &rng))
                    let latin = max(0, typed - han)
                    let source = han > latin ? "com.apple.inputmethod.SCIM.ITABC" : "com.apple.keylayout.ABC"
                    var d = StatDelta(time: t, bundleID: bundle, inputSourceID: source)
                    d.chars = CharCounts(han: han, latin: latin * 9 / 10, digit: latin / 20, other: latin / 20)
                    d.keystrokes = han * 3 + latin + typed / 6
                    d.backspaces = typed / Int.random(in: 9...20, using: &rng)
                    d.deletedChars = d.backspaces
                    d.activeMs = Int.random(in: 22_000...52_000, using: &rng)
                    if bundle == "com.apple.Terminal" || Int.random(in: 0..<12, using: &rng) == 0 {
                        d.estimatedChars = d.chars.total
                    }
                    if Int.random(in: 0..<5, using: &rng) == 0 { d.pastes = 1; d.pastedChars = Int.random(in: 10...200, using: &rng) }
                    if Int.random(in: 0..<6, using: &rng) == 0 { d.copies = 1 }
                    if Int.random(in: 0..<9, using: &rng) == 0 { d.undos = 1 }
                    batch.stats.append(d)
                    session.end = t + Double(d.activeMs) / 1000
                    session.chars += d.chars.total
                    session.keystrokes += d.keystrokes
                    session.backspaces += d.backspaces
                    session.peakKPM = max(session.peakKPM, d.keystrokes * 60_000 / max(1, d.activeMs) + 40)
                }
                if session.keystrokes > 0 { batch.sessions.append(session) }
            }

            // Key frequencies roughly follow English/pinyin letter use.
            if dayIndex < 120 {
                let order: [UInt16] = [14, 0, 34, 31, 45, 17, 4, 1, 32, 15, 37, 2, 5, 8, 46, 16, 13, 35, 11, 3, 40, 9, 38, 6, 7, 12]
                for (rank, code) in order.enumerated() {
                    let presses = Int(Double(900 - rank * 30) * intensity * Double.random(in: 0.8...1.2, using: &rng))
                    batch.keys.append(KeyStatDelta(time: dayStart + 43200, keyCode: code, presses: max(1, presses),
                                                   followedByBackspace: presses / Int.random(in: 14...40, using: &rng)))
                }
                for (code, share) in [(UInt16(49), 1.6), (51, 0.9), (36, 0.4), (43, 0.2), (47, 0.2), (18, 0.1), (19, 0.1)] {
                    batch.keys.append(KeyStatDelta(time: dayStart + 43200, keyCode: code,
                                                   presses: Int(900 * share * intensity), followedByBackspace: 0))
                }
            }
        }
        try store.apply(batch)
    }
}

extension DemoData {
    /// A few sample text segments for the demo Content page.
    public static func seedTexts(_ store: Store, cipher: ContentCipher, now: Date = Date()) throws {
        let samples: [(String, Double, String, [String])] = [
            ("com.apple.Notes", 9.4, "周会记录：本周完成了采集引擎和存储层，下周开始做分析页面。风险点是部分应用读不到输入框内容。", ["存贮", "分西"]),
            ("com.tencent.xinWeChat", 10.1, "好的，我下午三点前把文档发你", ["下午两点"]),
            ("com.apple.dt.Xcode", 10.6, "func settle() { guard !options.paused else { return } }", ["retrun", "optoins"]),
            ("com.electron.lark", 11.2, "这个方案我看了，整体没问题。有两个小建议：一是把估算值和精确值在界面上区分开，二是导出文件要加密。", ["两个小意见"]),
            ("com.apple.mail", 14.3, "Hi team, the first build is ready for testing. Notes and known gaps are in the README.", ["teh", "raedy"]),
            ("com.apple.Notes", 15.8, "待办：写 README 的架构图；补充导入导出的测试；检查深色模式下的对比度。", ["代办"]),
            ("com.google.Chrome", 16.5, "macOS accessibility API focused element value", []),
        ]
        let dayStart = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        var sessions: [SessionRecord] = []
        for (index, sample) in samples.enumerated() {
            let start = dayStart + sample.1 * 3600
            var s = SessionRecord(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
                                  bundleID: sample.0, start: start, end: start + 70)
            s.inserted = sample.2
            s.deleted = sample.3
            s.chars = CharCounts(counting: sample.2).total
            s.keystrokes = s.chars * 2
            sessions.append(s)
        }
        try store.apply(Batch(sessions: sessions), cipher: cipher)
    }
}
