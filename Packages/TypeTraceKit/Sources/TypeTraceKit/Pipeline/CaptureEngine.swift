import Foundation

/// What the Accessibility reader saw in the focused text element.
public enum FieldSnapshot: Sendable, Equatable {
    /// No readable text (precise layer off, unsupported app, too large, timed out).
    case unavailable
    /// A password field: nothing about it is recorded.
    case secure
    /// The full text of the focused element. `elementID` identifies the element.
    case text(elementID: String, text: String)
}

/// Turns key events and field snapshots into counters and (optionally) text.
///
/// Two layers feed it:
/// - every key updates the base counters at once and adds to a *pending
///   estimate* of the characters it produced;
/// - when a snapshot of the focused field arrives, the diff against the
///   previous snapshot replaces that estimate with what really reached the
///   screen. If no usable snapshot arrives, the estimate is kept and flagged.
///
/// Not thread-safe: drive it from one serial queue.
public struct CaptureEngine: Sendable {
    public struct Config: Sendable {
        /// Gaps shorter than this between keys count as active typing time.
        public var activeGap: TimeInterval = 5
        /// Typed characters accepted per printable key before the rest is
        /// treated as inserted (completions, text replacement).
        public var charsPerKeyCap = 2
        public init() {}
    }

    private struct Pending: Sendable {
        var estimate = CharCounts()
        var estimatedDeleted = 0
        var printableKeys = 0
        var sawDelete = false
        var sawCut = false
        var sawSelectAll = false
        var sawPaste = false
        var sawUndo = false
        var sawReturn = false
        var lastKey: KeyEvent?
    }

    public var config: Config
    /// When false the engine never waits for snapshots; estimates are final.
    public var preciseEnabled: Bool

    private var estimator = KeyEstimator()
    private var pending = Pending()
    private var baseline: (id: String, text: String)?
    private var lastKeyTime: TimeInterval?
    /// The last text-producing key, credited if the next key is a Backspace.
    private var lastTextKeyCode: UInt16?
    /// Letters counted as Latin while a composing input source was active. If the
    /// next diff replaces exactly these with Han characters, they were pinyin.
    private var suspectLatin: String?

    public init(config: Config = Config(), preciseEnabled: Bool = true) {
        self.config = config
        self.preciseEnabled = preciseEnabled
    }

    /// Whether an input-method composition is probably in progress.
    public var isComposing: Bool { estimator.isComposing }

    // MARK: Keys

    public mutating func key(_ e: KeyEvent) -> EngineOutput {
        var out = EngineOutput()
        var d = StatDelta(time: e.time, bundleID: e.bundleID, inputSourceID: e.inputSource.id)
        d.keystrokes = 1
        if let last = lastKeyTime {
            let gap = e.time - last
            if gap > 0 && gap < config.activeGap { d.activeMs = Int((gap * 1000).rounded()) }
        }
        lastKeyTime = e.time

        switch e.shortcut {
        case .paste: d.pastes = 1; pending.sawPaste = true
        case .copy: d.copies = 1
        case .cut: d.cuts = 1; pending.sawCut = true
        case .undo, .redo: d.undos = 1; pending.sawUndo = true
        case nil: break
        }

        let est = estimator.feed(e)
        var keyStat = KeyStatDelta(time: e.time, keyCode: e.keyCode, presses: 1)
        let isDelete = (e.keyClass == .backspace || e.keyClass == .forwardDelete) && !e.isCommandChord
        if isDelete {
            if est.compositionBackspace {
                d.compositionBackspaces = 1
            } else {
                d.backspaces = 1
                pending.sawDelete = true
                if let prev = lastTextKeyCode {
                    out.keys.append(KeyStatDelta(time: e.time, keyCode: prev, presses: 0, followedByBackspace: 1))
                    lastTextKeyCode = nil
                }
            }
        } else if e.producesText {
            pending.printableKeys += 1
            lastTextKeyCode = e.keyCode
        }
        if e.keyClass == .returnKey && e.shortcut == nil { pending.sawReturn = true }
        if e.isCommandChord && e.keyCode == 0 { pending.sawSelectAll = true }   // ⌘A
        keyStat.followedByBackspace = 0
        out.keys.append(keyStat)

        pending.estimate += est.chars
        pending.estimatedDeleted += est.deleted
        pending.lastKey = e
        out.stats.append(d)

        if !preciseEnabled { flushEstimate(into: &out) }
        return out
    }

    // MARK: Snapshots

    /// Call when typing has settled, with what the focused field now contains.
    public mutating func snapshot(_ snap: FieldSnapshot) -> EngineOutput {
        var out = EngineOutput()
        switch snap {
        case .secure:
            pending = Pending()
            estimator.reset()
            baseline = nil
        case .unavailable:
            flushEstimate(into: &out)
            baseline = nil
        case let .text(id, text):
            resolve(id: id, text: text, into: &out)
        }
        return out
    }

    /// Call when focus moves to another element or app. Pass the final state of
    /// the field being left to `snapshot(_:)` first if it can still be read.
    public mutating func focusChanged(to snap: FieldSnapshot) -> EngineOutput {
        var out = EngineOutput()
        flushEstimate(into: &out)
        estimator.reset()
        suspectLatin = nil
        if case let .text(id, text) = snap {
            baseline = (id, text)
        } else {
            baseline = nil
        }
        return out
    }

    /// Call after a few idle seconds: a composition that is still "open" by our
    /// reckoning has ended some other way (mouse pick, click elsewhere).
    public mutating func compositionTimedOut() {
        if preciseEnabled { estimator.reset() }
    }

    /// Emits whatever is still pending as an estimate (pause, quit).
    public mutating func flush() -> EngineOutput {
        var out = EngineOutput()
        flushEstimate(into: &out)
        return out
    }

    // MARK: Internals

    private mutating func flushEstimate(into out: inout EngineOutput) {
        defer { pending = Pending() }
        guard let key = pending.lastKey else { return }
        guard pending.estimate.total > 0 || pending.estimatedDeleted > 0 else { return }
        var d = StatDelta(time: key.time, bundleID: key.bundleID, inputSourceID: key.inputSource.id)
        d.chars = pending.estimate
        d.estimatedChars = pending.estimate.total
        d.deletedChars = pending.estimatedDeleted
        out.stats.append(d)
    }

    private mutating func resolve(id: String, text: String, into out: inout EngineOutput) {
        guard let base = baseline, base.id == id else {
            // No earlier state to compare with: the keys so far stay estimates.
            flushEstimate(into: &out)
            baseline = (id, text)
            return
        }
        guard let key = pending.lastKey else {
            // The field changed without any key press: not typing.
            baseline = (id, text)
            return
        }
        if pending.sawUndo {
            pending = Pending()
            baseline = (id, text)
            return
        }

        let diff = TextDiff(old: base.text, new: text)
        if diff.isEmpty {
            // Keys were pressed but the text is unchanged. During a composition
            // shown in a separate candidate window that is expected: keep waiting.
            if estimator.isComposing { return }
            if pending.sawReturn && pending.printableKeys > 0 {
                // Typed and sent before we could look (the field is empty again):
                // the keys are all we have.
                flushEstimate(into: &out)
            } else {
                pending = Pending()
            }
            return
        }

        let insertedVisible = diff.inserted.contains { !$0.isWhitespace }
        if pending.sawReturn && !pending.sawDelete && !insertedVisible && !diff.deleted.isEmpty {
            // The field emptied itself on Return (chat apps). That is a reset,
            // not a deletion; keys typed since the last snapshot stay estimates.
            flushEstimate(into: &out)
            baseline = (id, text)
            return
        }

        var inserted = diff.inserted
        var newBaseline = text
        var heldTail = 0
        if key.inputSource.kind.isComposing && estimator.isComposing {
            // Letters right at the end of the insertion may be uncommitted pinyin
            // shown inline. Leave them out of the baseline so the next diff sees
            // what they finally became.
            let tail = inserted.reversed().prefix { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == " ") }
            heldTail = tail.count
            if heldTail > 0 {
                inserted.removeLast(heldTail)
                if inserted.isEmpty && diff.deleted.isEmpty { return }
                let chars = Array(text)
                let cut = diff.prefixLength + inserted.count
                newBaseline = String(chars[..<cut]) + String(chars[(cut + heldTail)...])
            }
        }

        var d = StatDelta(time: key.time, bundleID: key.bundleID, inputSourceID: key.inputSource.id)
        var deletedText = ""

        let deletedIsLatinRun = !diff.deleted.isEmpty
            && diff.deleted.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == " ") }
        let insertedHasHan = inserted.unicodeScalars.contains(where: CharCounts.isHan)
        if key.inputSource.kind.isComposing && deletedIsLatinRun && insertedHasHan && !pending.sawDelete,
           diff.deleted == suspectLatin {
            // Inline pinyin that was already counted as Latin has now turned into
            // Han characters: take the Latin letters back out.
            d.chars.latin -= CharCounts(counting: diff.deleted).latin
        } else if diff.deleted.count == base.text.count, !pending.sawDelete, !pending.sawCut, !pending.sawSelectAll {
            // The whole field vanished without a delete key or Select All: the app
            // emptied it (a chat message was sent, a form was submitted). Sending
            // often clears the field a moment after Return, so this shows up with
            // the next key rather than with the Return itself. Not a correction.
        } else if pending.sawDelete || pending.sawCut || pending.printableKeys > 0 {
            d.deletedChars = CharCounts(counting: diff.deleted).total
            deletedText = diff.deleted
        }

        // Split what was inserted into "typed" (backed by key presses) and the rest.
        let budget = pending.printableKeys * config.charsPerKeyCap
        var typed = ""
        var visible = 0
        var excess = 0
        for ch in inserted {
            if ch.isWhitespace {
                if excess == 0 { typed.append(ch) }
            } else if visible < budget {
                typed.append(ch)
                visible += 1
            } else {
                excess += 1
            }
        }
        d.chars += CharCounts(counting: typed)
        if pending.sawPaste { d.pastedChars = excess } else { d.insertedChars = excess }

        if !d.isEmpty { out.stats.append(d) }
        // Anything that arrived together with a paste is never kept as text: there is
        // no telling the typed part from the clipboard part.
        let typedText = pending.sawPaste || (typed.trimmingCharacters(in: .newlines).isEmpty && visible == 0) ? "" : typed
        if !typedText.isEmpty || !deletedText.isEmpty {
            out.content.append(ContentPiece(time: key.time, bundleID: key.bundleID,
                                            inserted: typedText, deleted: deletedText))
        }

        suspectLatin = nil
        if key.inputSource.kind.isComposing && heldTail == 0 {
            let run = String(typed.reversed().prefix { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == " ") }.reversed())
            if run.contains(where: \.isLetter) { suspectLatin = run }
        }
        var next = Pending()
        if heldTail > 0 {
            // The held letters still need their key budget when they resolve.
            next.printableKeys = heldTail
            next.lastKey = key
        }
        pending = next
        baseline = (id, newBaseline)
    }
}
