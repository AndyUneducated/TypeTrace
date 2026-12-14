import Foundation
import Testing
@testable import TypeTraceKit

@Suite struct KeyClassifierTests {
    @Test func classesAndShortcuts() {
        #expect(KeyClassifier.classify(keyCode: 0, modifiers: []).keyClass == .letter)
        #expect(KeyClassifier.classify(keyCode: 18, modifiers: []).keyClass == .digit)
        #expect(KeyClassifier.classify(keyCode: 51, modifiers: []).keyClass == .backspace)
        #expect(KeyClassifier.classify(keyCode: 9, modifiers: .command).shortcut == .paste)
        #expect(KeyClassifier.classify(keyCode: 6, modifiers: [.command, .shift]).shortcut == .redo)
        let chord = KeyClassifier.classify(keyCode: 1, modifiers: .command)
        #expect(chord.shortcut == nil && chord.isCommandChord)
    }
}

@Suite struct PinyinTests {
    @Test(arguments: [
        ("nihao", 2), ("xian", 1), ("xi'an", 2), ("nh", 2), ("zhongguo", 2), ("wo", 1),
        ("fangan", 2), ("shuang", 1), ("women", 2), ("zhuangtai", 2), ("", 0), ("lve", 1),
    ])
    func syllables(buffer: String, expected: Int) {
        #expect(Pinyin.syllableCount(buffer) == expected)
    }
}

@Suite struct CharCountsTests {
    @Test func countsByScriptAndSkipsWhitespace() {
        let c = CharCounts(counting: "你好 world 123!\n，é")
        #expect(c == CharCounts(han: 2, latin: 6, digit: 3, other: 2))
    }
}

@Suite struct TextDiffTests {
    @Test func insertion() {
        let d = TextDiff(old: "hello", new: "hello world")
        #expect(d.deleted == "" && d.inserted == " world" && d.prefixLength == 5)
    }

    @Test func deletionAndReplacement() {
        #expect(TextDiff(old: "hello", new: "hell").deleted == "o")
        let d = TextDiff(old: "hello world", new: "hello x")
        #expect(d.deleted == "world" && d.inserted == "x")
        #expect(TextDiff(old: "same", new: "same").isEmpty)
    }

    @Test func repeatedCharactersStayContiguous() {
        let d = TextDiff(old: "aaa", new: "aaaa")
        #expect(d.deleted == "" && d.inserted == "a")
    }
}

@Suite struct ContentCipherTests {
    @Test func roundTripAndWrongKey() throws {
        let cipher = ContentCipher(keyData: ContentCipher.generateKeyData())
        let sealed = try cipher.seal("你好, world")
        #expect(try cipher.open(sealed) == "你好, world")
        #expect(!sealed.contains(Data("world".utf8)))
        let other = ContentCipher(keyData: ContentCipher.generateKeyData())
        #expect(throws: (any Error).self) { try other.open(sealed) }
    }
}
