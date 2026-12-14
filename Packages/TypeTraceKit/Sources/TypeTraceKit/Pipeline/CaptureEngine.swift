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
        /// How long after Return a vanished field is still read as "the app sent it".
        public var clearAfterReturnWindow: TimeInterval = 3
        public init() {}
    }

    private struct Pending: Sendable {
        var estimate = CharCounts()
        var estimatedDeleted = 0
        var printableKeys = 0
        var sawDelete = false
        /// Backspace / Delete presses that acted on on-screen text.
        var deleteKeys = 0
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
    /// When true, every decision is described in `EngineOutput.trace`.
    public var traceEnabled = false

    private var estimator = KeyEstimator()
    private var pending = Pending()
    private var baseline: (id: String, text: String)?
    private var lastKeyTime: TimeInterval?
    /// The last text-producing key, credited if the next key is a Backspace.
    private var lastTextKeyCode: UInt16?
    /// Letters counted as Latin while a composing input source was active. If the
    /// next diff replaces exactly these with Han characters, they were pinyin.
    private var suspectLatin: String?
    /// Return was pressed and the field has not visibly changed since: an app that
    /// "sends" on Return may still be about to empty it.
    private var returnedAt: TimeInterval?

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
                pending.deleteKeys += 1
                if let prev = lastTextKeyCode {
                    out.keys.append(KeyStatDelta(time: e.time, keyCode: prev, presses: 0, followedByBackspace: 1))
                    lastTextKeyCode = nil
                }
            }
        } else if e.producesText {
            pending.printableKeys += 1
            lastTextKeyCode = e.keyCode
        }
        if e.keyClass == .returnKey && e.shortcut == nil {
            pending.sawReturn = true
            returnedAt = e.time
        }
        if e.isCommandChord && e.keyCode == 0 { pending.sawSelectAll = true }   // ⌘A
        keyStat.followedByBackspace = 0
        out.keys.append(keyStat)

        pending.estimate += est.chars
        pending.estimatedDeleted += est.deleted
        pending.lastKey = e
        out.stats.append(d)
        if traceEnabled {
            out.trace.append("key class=\(e.keyClass.rawValue) shortcut=\(e.shortcut?.rawValue ?? "-") chord=\(e.isCommandChord) src=\(e.inputSource.kind.rawValue) composing=\(estimator.isComposing) bs=\(d.backspaces) cbs=\(d.compositionBackspaces)")
        }

        if !preciseEnabled { flushEstimate(into: &out) }
        return out
    }

    // MARK: Snapshots

    /// Call when typing has settled, with what the focused field now contains.
    public mutating func snapshot(_ snap: FieldSnapshot) -> EngineOutput {
        var out = EngineOutput()
        switch snap {
        case .secure:
            note("snapshot secure: dropped", &out)
            pending = Pending()
            estimator.reset()
            baseline = nil
        case .unavailable:
            note("snapshot unavailable: estimate chars=\(pending.estimate.total) del=\(pending.estimatedDeleted)", &out)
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
        note("focus changed: pendingKeys=\(pending.printableKeys) estimate=\(pending.estimate.total)", &out)
        flushEstimate(into: &out)
        estimator.reset()
        suspectLatin = nil
        returnedAt = nil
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

    private func note(_ text: @autoclosure () -> String, _ out: inout EngineOutput) {
        if traceEnabled { out.trace.append(text()) }
    }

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

    /// Characters typed and deleted again between two snapshots never show up in
    /// a diff. The keys tell us they existed: more characters were typed than
    /// arrived, and Backspace was pressed. They are counted as typed (flagged as
    /// estimated, since their content is unknown) and as deleted.
    private func hiddenCorrection(visibleInserted: Int, oldTextDeleted: Bool, key: KeyEvent) -> StatDelta? {
        guard pending.deleteKeys > 0, !pending.sawPaste, !pending.sawUndo else { return nil }
        // Under an input method the key estimate counts syllables, which can exceed
        // the characters that arrive for other reasons; when older text was deleted
        // as well, the two cannot be told apart, so claim nothing.
        if key.inputSource.kind.isComposing && oldTextDeleted { return nil }
        let hidden = min(pending.deleteKeys, pending.estimate.total - visibleInserted)
        guard hidden > 0 else { return nil }
        var d = StatDelta(time: key.time, bundleID: key.bundleID, inputSourceID: key.inputSource.id)
        if key.inputSource.kind.isComposing { d.chars.han = hidden } else { d.chars.latin = hidden }
        d.estimatedChars = hidden
        d.deletedChars = hidden
        return d
    }

    private mutating func resolve(id: String, text: String, into out: inout EngineOutput) {
        guard let base = baseline, base.id == id else {
            // No earlier state to compare with: the keys so far stay estimates.
            note("resolve no-baseline: estimate chars=\(pending.estimate.total)", &out)
            flushEstimate(into: &out)
            baseline = (id, text)
            return
        }
        guard let key = pending.lastKey else {
            // The field changed without any key press: not typing.
            if base.text != text {
                note("resolve no-keys: field changed by \(text.count - base.text.count)", &out)
                returnedAt = nil
            }
            baseline = (id, text)
            return
        }
        if pending.sawUndo {
            note("resolve undo: ignored", &out)
            pending = Pending()
            baseline = (id, text)
            return
        }

        var diff = TextDiff(old: base.text, new: text)
        var clearedAfterReturn = false
        // Only shortly after Return: later on, the same picture would more likely be
        // the user replacing text by hand.
        let justReturned = returnedAt.map { key.time - $0 <= config.clearAfterReturnWindow } ?? false
        if justReturned, !diff.isEmpty, !diff.deleted.isEmpty,
           !pending.sawDelete, !pending.sawCut, !pending.sawSelectAll,
           text.filter({ !$0.isWhitespace }).count <= pending.printableKeys * config.charsPerKeyCap {
            // After Return the old text is gone and the field holds no more than what
            // was just typed: the app sent the message and emptied the field, and
            // this is a fresh start. (A plain diff could pair up letters the old and
            // new text happen to share and call the rest a deletion.)
            diff = TextDiff(old: "", new: text)
            clearedAfterReturn = true
        }
        if diff.isEmpty {
            // Keys were pressed but the text is unchanged. During a composition
            // shown in a separate candidate window that is expected: keep waiting.
            note("resolve empty-diff: composing=\(estimator.isComposing) keys=\(pending.printableKeys) sawDelete=\(pending.sawDelete) sawReturn=\(pending.sawReturn)", &out)
            if estimator.isComposing { return }
            if var hidden = hiddenCorrection(visibleInserted: 0, oldTextDeleted: false, key: key) {
                // Typed and backspaced away again before we looked: nothing is left
                // on screen, but it was typed and it was corrected.
                if pending.sawReturn {
                    // …and the rest was sent before we looked: count every key's worth.
                    hidden.chars = pending.estimate
                    hidden.estimatedChars = pending.estimate.total
                }
                out.stats.append(hidden)
                pending = Pending()
            } else if pending.sawReturn && pending.printableKeys > 0 {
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
            note("resolve cleared-on-return: dropped del=\(diff.deleted.count) estimate=\(pending.estimate.total)", &out)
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
                if inserted.isEmpty && diff.deleted.isEmpty {
                    note("resolve held: tail=\(heldTail)", &out)
                    return
                }
                let chars = Array(text)
                let cut = diff.prefixLength + inserted.count
                newBaseline = String(chars[..<cut]) + String(chars[(cut + heldTail)...])
            }
        }

        var d = StatDelta(time: key.time, bundleID: key.bundleID, inputSourceID: key.inputSource.id)
        var deletedText = ""
        var rule = clearedAfterReturn ? "cleared-after-return" : "none"

        let deletedIsLatinRun = !diff.deleted.isEmpty
            && diff.deleted.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == " ") }
        let insertedHasHan = inserted.unicodeScalars.contains(where: CharCounts.isHan)
        if key.inputSource.kind.isComposing && deletedIsLatinRun && insertedHasHan && !pending.sawDelete,
           diff.deleted == suspectLatin {
            // Inline pinyin that was already counted as Latin has now turned into
            // Han characters: take the Latin letters back out.
            d.chars.latin -= CharCounts(counting: diff.deleted).latin
            rule = "pinyin-take-back"
        } else if !diff.deleted.isEmpty, diff.deleted.count == base.text.count,
                  !pending.sawDelete, !pending.sawCut, !pending.sawSelectAll {
            // The whole field vanished without a delete key or Select All: the app
            // emptied it (a chat message was sent, a form was submitted). Sending
            // often clears the field a moment after Return, so this shows up with
            // the next key rather than with the Return itself. Not a correction.
            rule = "cleared-by-app"
        } else if !diff.deleted.isEmpty, pending.sawDelete || pending.sawCut || pending.printableKeys > 0 {
            d.deletedChars = CharCounts(counting: diff.deleted).total
            deletedText = diff.deleted
            rule = "deleted"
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
        if pending.sawReturn, visible == 0, excess == 0, !pending.sawDelete, !pending.sawPaste, pending.estimate.total > 0 {
            // Keys were typed and Return was pressed, yet nothing visible arrived:
            // the message was sent and the field emptied before we looked (an editor
            // may leave an empty line behind). The keys are all there is to count.
            d.chars += pending.estimate
            d.estimatedChars += pending.estimate.total
            rule += "+sent-unseen\(pending.estimate.total)"
        }
        if let hidden = hiddenCorrection(visibleInserted: visible + excess, oldTextDeleted: !diff.deleted.isEmpty, key: key) {
            d.chars += hidden.chars
            d.estimatedChars += hidden.estimatedChars
            d.deletedChars += hidden.deletedChars
            rule += "+hidden\(hidden.deletedChars)"
        }
        if pending.sawPaste { d.pastedChars = excess } else { d.insertedChars = excess }

        note("resolve diff: base=\(base.text.count) del=\(diff.deleted.count) ins=\(diff.inserted.count) held=\(heldTail) keys=\(pending.printableKeys) budget=\(budget) sawDelete=\(pending.sawDelete) paste=\(pending.sawPaste) composing=\(estimator.isComposing) rule=\(rule) -> han=\(d.chars.han) latin=\(d.chars.latin) other=\(d.chars.digit + d.chars.other) excess=\(excess) deleted=\(d.deletedChars)", &out)
        if !d.isEmpty { out.stats.append(d) }
        if clearedAfterReturn || !(pending.sawReturn && diff.deleted.isEmpty && inserted.allSatisfy(\.isWhitespace)) {
            returnedAt = nil
        }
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
