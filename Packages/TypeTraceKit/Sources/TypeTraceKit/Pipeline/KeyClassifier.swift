import Foundation

/// Maps a macOS virtual key code and modifier state to a `KeyClass` / `Shortcut`.
/// Key codes are the ANSI virtual key codes (kVK_*), which describe physical
/// positions; that is exactly what a keyboard heat-map wants.
public enum KeyClassifier {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let control = Modifiers(rawValue: 4)
        public static let option = Modifiers(rawValue: 8)
    }

    public struct Result: Sendable, Equatable {
        public var keyClass: KeyClass
        public var shortcut: Shortcut?
        public var isCommandChord: Bool
    }

    static let letters: Set<UInt16> = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17, 31, 32, 34, 35, 37, 38, 40, 45, 46,
    ]
    static let digits: Set<UInt16> = [18, 19, 20, 21, 22, 23, 25, 26, 28, 29,
                                      82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
    static let punctuation: Set<UInt16> = [24, 27, 30, 33, 39, 41, 42, 43, 44, 47, 50, 10,
                                           65, 67, 69, 75, 78, 81]
    static let navigation: Set<UInt16> = [123, 124, 125, 126, 115, 116, 119, 121]
    static let function: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                        105, 107, 113, 106, 64, 79, 80, 90, 114]

    public static func classify(keyCode: UInt16, modifiers: Modifiers) -> Result {
        let keyClass: KeyClass
        switch keyCode {
        case 49: keyClass = .space
        case 36, 76: keyClass = .returnKey
        case 48: keyClass = .tab
        case 53: keyClass = .escape
        case 51: keyClass = .backspace
        case 117: keyClass = .forwardDelete
        case _ where letters.contains(keyCode): keyClass = .letter
        case _ where digits.contains(keyCode): keyClass = .digit
        case _ where punctuation.contains(keyCode): keyClass = .punctuation
        case _ where navigation.contains(keyCode): keyClass = .navigation
        case _ where function.contains(keyCode): keyClass = .function
        default: keyClass = .other
        }

        var shortcut: Shortcut?
        if modifiers.contains(.command), !modifiers.contains(.control), !modifiers.contains(.option) {
            switch keyCode {
            case 9: shortcut = .paste                                   // V
            case 8: shortcut = .copy                                    // C
            case 7: shortcut = .cut                                     // X
            case 6: shortcut = modifiers.contains(.shift) ? .redo : .undo  // Z
            default: break
            }
        }
        let chord = shortcut == nil && (modifiers.contains(.command) || modifiers.contains(.control))
        return Result(keyClass: keyClass, shortcut: shortcut, isCommandChord: chord)
    }
}

extension KeyClassifier {
    /// QWERTY letter for an ANSI key code. Used only in memory, to segment a
    /// pinyin buffer; never stored.
    public static func letter(for keyCode: UInt16) -> Character? {
        letterTable[keyCode]
    }

    public static let apostropheKeyCode: UInt16 = 39

    static let letterTable: [UInt16: Character] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b",
        12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 31: "o", 32: "u", 34: "i", 35: "p",
        37: "l", 38: "j", 40: "k", 45: "n", 46: "m",
    ]
}
