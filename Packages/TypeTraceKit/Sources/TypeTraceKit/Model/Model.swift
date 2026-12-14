import Foundation

public enum TypeTraceKit {
    public static let schemaVersion = 1
}

/// Coarse class of a key press. The raw key sequence is never persisted; only
/// counters derived from these classes are.
public enum KeyClass: String, Sendable, Codable {
    case letter, digit, punctuation, space, returnKey, tab, escape
    case backspace, forwardDelete, navigation, function, other

    /// Keys that normally put a character on screen.
    public var isPrintable: Bool {
        switch self {
        case .letter, .digit, .punctuation, .space: true
        default: false
        }
    }
}

public enum Shortcut: String, Sendable, Codable {
    case paste, copy, cut, undo, redo
}

/// What kind of text an input source produces. Decides how keys are estimated.
public enum InputKind: String, Sendable, Codable {
    /// Keys map straight to characters (ABC, US, Dvorak, …).
    case latin
    /// Pinyin-style Chinese input: letters compose, a commit key produces Han characters.
    case pinyin
    /// Any other composing input method (Wubi, Japanese, Korean, …).
    case otherComposing

    public var isComposing: Bool { self != .latin }
}

public struct InputSource: Sendable, Hashable, Codable {
    public var id: String
    public var kind: InputKind

    public init(id: String, kind: InputKind) {
        self.id = id
        self.kind = kind
    }

    public static let unknown = InputSource(id: "unknown", kind: .latin)
}

/// One key press, as delivered by the event tap adapter.
public struct KeyEvent: Sendable {
    /// Seconds since 1970.
    public var time: TimeInterval
    public var keyCode: UInt16
    public var keyClass: KeyClass
    public var shortcut: Shortcut?
    /// A ⌘/⌃ chord that is not one of the tracked shortcuts (never produces text).
    public var isCommandChord: Bool
    public var isRepeat: Bool
    public var bundleID: String
    public var inputSource: InputSource

    public init(time: TimeInterval, keyCode: UInt16, keyClass: KeyClass, shortcut: Shortcut? = nil,
                isCommandChord: Bool = false, isRepeat: Bool = false, bundleID: String,
                inputSource: InputSource) {
        self.time = time
        self.keyCode = keyCode
        self.keyClass = keyClass
        self.shortcut = shortcut
        self.isCommandChord = isCommandChord
        self.isRepeat = isRepeat
        self.bundleID = bundleID
        self.inputSource = inputSource
    }

    /// True when this key can put a character on screen.
    public var producesText: Bool {
        shortcut == nil && !isCommandChord && keyClass.isPrintable
    }
}

/// Character totals by script. Whitespace is never counted as a character.
public struct CharCounts: Sendable, Equatable, Codable {
    public var han = 0
    public var latin = 0
    public var digit = 0
    public var other = 0

    public init(han: Int = 0, latin: Int = 0, digit: Int = 0, other: Int = 0) {
        self.han = han
        self.latin = latin
        self.digit = digit
        self.other = other
    }

    public var total: Int { han + latin + digit + other }

    public static func + (a: CharCounts, b: CharCounts) -> CharCounts {
        CharCounts(han: a.han + b.han, latin: a.latin + b.latin, digit: a.digit + b.digit, other: a.other + b.other)
    }

    public static func += (a: inout CharCounts, b: CharCounts) { a = a + b }

    /// Counts the characters of `text` by script, skipping whitespace.
    public init(counting text: some StringProtocol) {
        for ch in text {
            guard let scalar = ch.unicodeScalars.first else { continue }
            if ch.isWhitespace || ch.isNewline { continue }
            if CharCounts.isHan(scalar) {
                han += 1
            } else if ch.isLetter && scalar.isASCII || CharCounts.isLatinLetter(scalar) {
                latin += 1
            } else if ch.isNumber {
                digit += 1
            } else {
                other += 1
            }
        }
    }

    public static func isHan(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF,
             0x20000...0x2EBEF, 0x30000...0x323AF, 0x3007:
            true
        default:
            false
        }
    }

    static func isLatinLetter(_ s: Unicode.Scalar) -> Bool {
        // Latin-1 Supplement and Latin Extended letters (é, ü, ñ, …).
        (0x00C0...0x024F).contains(s.value) && s.properties.isAlphabetic
    }
}

/// An increment to one minute bucket. Everything the pipeline learns is expressed
/// as deltas, so the store only ever adds.
public struct StatDelta: Sendable, Equatable {
    public var time: TimeInterval
    public var bundleID: String
    public var inputSourceID: String

    public var keystrokes = 0
    public var chars = CharCounts()
    /// How many of `chars` are estimates rather than read from the screen.
    public var estimatedChars = 0
    /// Characters that appeared without matching key presses (completions, replacements).
    public var insertedChars = 0
    public var pastedChars = 0
    public var backspaces = 0
    /// Backspaces that edited an input-method buffer rather than on-screen text.
    public var compositionBackspaces = 0
    public var deletedChars = 0
    public var pastes = 0
    public var copies = 0
    public var cuts = 0
    public var undos = 0
    public var activeMs = 0

    public init(time: TimeInterval, bundleID: String, inputSourceID: String) {
        self.time = time
        self.bundleID = bundleID
        self.inputSourceID = inputSourceID
    }

    public var isEmpty: Bool {
        keystrokes == 0 && chars == CharCounts() && estimatedChars == 0 && insertedChars == 0 && pastedChars == 0
            && backspaces == 0 && compositionBackspaces == 0 && deletedChars == 0 && pastes == 0
            && copies == 0 && cuts == 0 && undos == 0 && activeMs == 0
    }
}

/// Text that was typed (or deleted), for optional content recording.
public struct ContentPiece: Sendable, Equatable {
    public var time: TimeInterval
    public var bundleID: String
    public var inserted: String
    public var deleted: String

    public init(time: TimeInterval, bundleID: String, inserted: String, deleted: String) {
        self.time = time
        self.bundleID = bundleID
        self.inserted = inserted
        self.deleted = deleted
    }
}

/// Per-key counters for the keyboard heat-map.
public struct KeyStatDelta: Sendable, Equatable {
    public var time: TimeInterval
    public var keyCode: UInt16
    public var presses = 0
    public var followedByBackspace = 0
}

/// Everything the engine emits for one input.
public struct EngineOutput: Sendable {
    public var stats: [StatDelta] = []
    public var keys: [KeyStatDelta] = []
    public var content: [ContentPiece] = []
    /// Decision notes for the optional diagnostic log. Numbers and rule names only, never text.
    public var trace: [String] = []

    public init() {}

    public mutating func merge(_ other: EngineOutput) {
        stats += other.stats
        keys += other.keys
        content += other.content
        trace += other.trace
    }
}
