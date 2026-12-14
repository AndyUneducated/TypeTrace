import Foundation

/// The fallback layer: estimates on-screen characters from key presses alone.
/// It also tracks whether an input-method composition is *probably* in
/// progress. That is only a hint — the precise layer treats the screen as truth.
public struct KeyEstimator: Sendable {
    public struct Estimate: Sendable, Equatable {
        public var chars = CharCounts()
        /// Estimated on-screen characters removed by this key.
        public var deleted = 0
        /// The key edited the composition buffer instead of on-screen text.
        public var compositionBackspace = false
    }

    private var buffer = ""

    public init() {}

    public var isComposing: Bool { !buffer.isEmpty }

    public mutating func reset() { buffer = "" }

    public mutating func feed(_ e: KeyEvent) -> Estimate {
        var est = Estimate()
        if e.shortcut != nil || e.isCommandChord { return est }

        guard e.inputSource.kind.isComposing else {
            buffer = ""
            switch e.keyClass {
            case .letter: est.chars.latin = 1
            case .digit: est.chars.digit = 1
            case .punctuation: est.chars.other = 1
            case .backspace, .forwardDelete: est.deleted = 1
            default: break
            }
            return est
        }

        switch e.keyClass {
        case .letter:
            buffer.append(KeyClassifier.letter(for: e.keyCode) ?? "x")
        case .punctuation where isComposing && e.keyCode == KeyClassifier.apostropheKeyCode:
            buffer.append("'")
        case .backspace:
            if isComposing {
                buffer.removeLast()
                est.compositionBackspace = true
            } else {
                est.deleted = 1
            }
        case .forwardDelete:
            if !isComposing { est.deleted = 1 }
        case .space, .digit:
            if isComposing {
                est.chars.han = committedCount(kind: e.inputSource.kind)
                buffer = ""
            } else if e.keyClass == .digit {
                est.chars.digit = 1
            }
        case .returnKey:
            // Return commits the raw letters as typed.
            est.chars.latin = buffer.filter(\.isLetter).count
            buffer = ""
        case .punctuation:
            if isComposing {
                est.chars.han = committedCount(kind: e.inputSource.kind)
                buffer = ""
            }
            est.chars.other = 1
        case .escape:
            buffer = ""
        default:
            break
        }
        return est
    }

    private func committedCount(kind: InputKind) -> Int {
        switch kind {
        case .pinyin: Pinyin.syllableCount(buffer)
        // No syllable model for other input methods: roughly three keys per character.
        default: max(1, (buffer.count + 2) / 3)
        }
    }
}
