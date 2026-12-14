import Foundation
@testable import TypeTraceKit

let latinSource = InputSource(id: "com.apple.keylayout.ABC", kind: .latin)
let pinyinSource = InputSource(id: "com.apple.inputmethod.SCIM.ITABC", kind: .pinyin)

/// Builds key events with a running clock, so tests read like typing.
struct Typist {
    var time: TimeInterval = 1_800_000_000
    var bundleID = "com.apple.Notes"
    var source = latinSource
    var step: TimeInterval = 0.2

    static let codes: [Character: UInt16] = Dictionary(
        uniqueKeysWithValues: KeyClassifier.letterTable.map { ($0.value, $0.key) })

    mutating func event(_ keyCode: UInt16, _ mods: KeyClassifier.Modifiers = []) -> KeyEvent {
        time += step
        let r = KeyClassifier.classify(keyCode: keyCode, modifiers: mods)
        return KeyEvent(time: time, keyCode: keyCode, keyClass: r.keyClass, shortcut: r.shortcut,
                        isCommandChord: r.isCommandChord, bundleID: bundleID, inputSource: source)
    }

    mutating func letters(_ text: String) -> [KeyEvent] {
        text.map { event(Typist.codes[$0]!) }
    }

    mutating func space() -> KeyEvent { event(49) }
    mutating func returnKey() -> KeyEvent { event(36) }
    mutating func backspace() -> KeyEvent { event(51) }
    mutating func escape() -> KeyEvent { event(53) }
    mutating func tab() -> KeyEvent { event(48) }
    mutating func paste() -> KeyEvent { event(9, .command) }
    mutating func undo() -> KeyEvent { event(6, .command) }
}

/// Sums engine output so assertions can look at totals.
struct Tally {
    var keystrokes = 0
    var chars = CharCounts()
    var estimated = 0
    var inserted = 0
    var pasted = 0
    var backspaces = 0
    var compositionBackspaces = 0
    var deleted = 0
    var content: [ContentPiece] = []
    var keys: [KeyStatDelta] = []

    mutating func add(_ out: EngineOutput) {
        for d in out.stats {
            keystrokes += d.keystrokes
            chars += d.chars
            estimated += d.estimatedChars
            inserted += d.insertedChars
            pasted += d.pastedChars
            backspaces += d.backspaces
            compositionBackspaces += d.compositionBackspaces
            deleted += d.deletedChars
        }
        content += out.content
        keys += out.keys
    }
}

extension CaptureEngine {
    mutating func type(_ events: [KeyEvent], into tally: inout Tally) {
        for e in events { tally.add(key(e)) }
    }
}

func field(_ text: String, id: String = "field") -> FieldSnapshot {
    .text(elementID: id, text: text)
}
