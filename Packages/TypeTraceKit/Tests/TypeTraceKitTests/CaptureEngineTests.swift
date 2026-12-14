import Foundation
import Testing
@testable import TypeTraceKit

@Suite struct EstimateLayerTests {
    @Test func latinKeysCountOneEachAndAreFlagged() {
        var engine = CaptureEngine(preciseEnabled: false)
        var typist = Typist(), tally = Tally()
        engine.type(typist.letters("hello") + [typist.space()] + typist.letters("you"), into: &tally)
        #expect(tally.keystrokes == 9)
        #expect(tally.chars == CharCounts(latin: 8))
        #expect(tally.estimated == 8)
    }

    @Test func pinyinCommitCountsSyllables() {
        var engine = CaptureEngine(preciseEnabled: false)
        var typist = Typist(source: pinyinSource), tally = Tally()
        engine.type(typist.letters("nihao") + [typist.space()], into: &tally)
        #expect(tally.chars == CharCounts(han: 2))
        #expect(tally.estimated == 2)
    }

    @Test func returnCommitsRawLettersAndBackspaceEditsBuffer() {
        var engine = CaptureEngine(preciseEnabled: false)
        var typist = Typist(source: pinyinSource), tally = Tally()
        engine.type(typist.letters("gitx") + [typist.backspace(), typist.returnKey()], into: &tally)
        #expect(tally.chars == CharCounts(latin: 3))
        #expect(tally.compositionBackspaces == 1)
        #expect(tally.backspaces == 0)
        #expect(tally.deleted == 0)
    }

    @Test func unavailableSnapshotKeepsEstimate() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        engine.type(typist.letters("ls"), into: &tally)
        #expect(tally.chars.total == 0)
        tally.add(engine.snapshot(.unavailable))
        #expect(tally.chars == CharCounts(latin: 2) && tally.estimated == 2)
    }
}

@Suite struct PreciseLayerTests {
    @Test func latinTypingIsExact() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hi"), into: &tally)
        tally.add(engine.snapshot(field("hi")))
        #expect(tally.chars == CharCounts(latin: 2))
        #expect(tally.estimated == 0)
        #expect(tally.content.map(\.inserted) == ["hi"])
    }

    @Test func inlinePinyinIsHeldUntilCommitted() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("nihao"), into: &tally)
        tally.add(engine.snapshot(field("ni hao")))
        #expect(tally.chars.total == 0)
        engine.type([typist.space()], into: &tally)
        tally.add(engine.snapshot(field("你好")))
        #expect(tally.chars == CharCounts(han: 2))
        #expect(tally.estimated == 0 && tally.inserted == 0 && tally.deleted == 0)
        #expect(tally.content.map(\.inserted) == ["你好"])
    }

    @Test func longPhraseKeepsItsKeyBudgetAcrossHeldSnapshots() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("开头")))
        engine.type(typist.letters("jintiantianqi"), into: &tally)
        tally.add(engine.snapshot(field("开头jin tian tian qi")))
        engine.type([typist.space()], into: &tally)
        tally.add(engine.snapshot(field("开头今天天气")))
        #expect(tally.chars == CharCounts(han: 4))
        #expect(tally.inserted == 0)
    }

    @Test func englishTypedInsideChineseInputMethod() {
        // Shift toggles to English without changing the input source.
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hello"), into: &tally)
        tally.add(engine.snapshot(field("hello")))
        #expect(tally.chars.total == 0)
        engine.type([typist.space()], into: &tally)
        tally.add(engine.snapshot(field("hello ")))
        #expect(tally.chars == CharCounts(latin: 5))
    }

    @Test func escapeCancelsComposition() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("ni"), into: &tally)
        tally.add(engine.snapshot(field("ni")))
        engine.type([typist.escape()], into: &tally)
        tally.add(engine.snapshot(field("")))
        #expect(tally.chars.total == 0 && tally.deleted == 0 && tally.estimated == 0)
    }

    @Test func candidatePickedWithMouse() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("nihao"), into: &tally)
        tally.add(engine.snapshot(field("ni hao")))
        engine.compositionTimedOut()
        tally.add(engine.snapshot(field("你好")))
        #expect(tally.chars == CharCounts(han: 2))
    }

    @Test func pinyinCountedAsLatinIsTakenBackWhenItResolves() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("ni"), into: &tally)
        engine.compositionTimedOut()
        tally.add(engine.snapshot(field("ni")))
        #expect(tally.chars == CharCounts(latin: 2))
        engine.type([typist.space()], into: &tally)
        tally.add(engine.snapshot(field("你")))
        #expect(tally.chars == CharCounts(han: 1))
        #expect(tally.deleted == 0)
    }

    @Test func replacingSelectedEnglishWithChineseIsNotATakeBack() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("say hello")))
        engine.type(typist.letters("nihao") + [typist.space()], into: &tally)
        tally.add(engine.snapshot(field("say 你好")))
        #expect(tally.chars == CharCounts(han: 2))
        #expect(tally.deleted == 5)
    }

    @Test func candidateWindowWithoutInlineText() {
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("wo"), into: &tally)
        tally.add(engine.snapshot(field("")))
        engine.type([typist.space()], into: &tally)
        tally.add(engine.snapshot(field("我")))
        #expect(tally.chars == CharCounts(han: 1))
    }

    @Test func backspaceCountsDeletedTextAndBlamesPreviousKey() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hell")))
        engine.type(typist.letters("p"), into: &tally)
        tally.add(engine.snapshot(field("hellp")))
        engine.type([typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("hell")))
        #expect(tally.backspaces == 1 && tally.deleted == 1)
        #expect(tally.content.last?.deleted == "p")
        let blamed = tally.keys.filter { $0.followedByBackspace > 0 }
        #expect(blamed.map(\.keyCode) == [Typist.codes["p"]!])
    }

    @Test func quickCorrectionInsideOneSnapshotWindowIsCounted() {
        // "hello" then two backspaces, all before the field is read: only "hel" is visible.
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hello") + [typist.backspace(), typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("hel")))
        #expect(tally.chars == CharCounts(latin: 5))
        #expect(tally.backspaces == 2 && tally.deleted == 2 && tally.estimated == 2)
    }

    @Test func typedAndFullyErasedBeforeAnySnapshot() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("keep")))
        engine.type(typist.letters("ab") + [typist.backspace(), typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("keep")))
        #expect(tally.chars == CharCounts(latin: 2) && tally.deleted == 2)
    }

    @Test func quickCorrectionThatAlsoRemovesOlderText() {
        // "c" typed, then two backspaces: the new "c" and the older "b" are gone.
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("ab")))
        engine.type(typist.letters("c") + [typist.backspace(), typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("a")))
        #expect(tally.chars == CharCounts(latin: 1) && tally.deleted == 2)
    }

    @Test func plainBackspaceIsNotDoubleCounted() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hello")))
        engine.type([typist.backspace(), typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("hel")))
        #expect(tally.chars.total == 0 && tally.deleted == 2 && tally.estimated == 0)
    }

    @Test func selectionReplaceCountsBoth() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hello world")))
        engine.type(typist.letters("x"), into: &tally)
        tally.add(engine.snapshot(field("hello x")))
        #expect(tally.chars == CharCounts(latin: 1) && tally.deleted == 5)
    }

    @Test func fieldClearedOnReturnIsNotADeletion() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hel"), into: &tally)
        tally.add(engine.snapshot(field("hel")))
        engine.type(typist.letters("lo") + [typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("")))
        #expect(tally.deleted == 0)
        #expect(tally.chars == CharCounts(latin: 5))
        #expect(tally.estimated == 2)
    }

    @Test func fieldClearedShortlyAfterReturnIsNotADeletion() {
        // The app empties the field only after our post-Return read.
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hello"), into: &tally)
        tally.add(engine.snapshot(field("hello")))
        engine.type([typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("hello")))
        engine.type(typist.letters("y"), into: &tally)
        tally.add(engine.snapshot(field("y")))
        #expect(tally.deleted == 0)
        #expect(tally.chars == CharCounts(latin: 6))
    }

    @Test func fieldClearedAfterReturnWithSharedLetters() {
        // Seen live: "hello" sent, then "yo" typed. The two share a final "o".
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hello"), into: &tally)
        tally.add(engine.snapshot(field("hello")))
        engine.type([typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("hello")))
        engine.type(typist.letters("yo"), into: &tally)
        tally.add(engine.snapshot(field("yo")))
        #expect(tally.deleted == 0)
        #expect(tally.chars == CharCounts(latin: 7))
    }

    @Test func fieldSeenEmptyOnAFollowUpReadAfterReturn() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("hello"), into: &tally)
        tally.add(engine.snapshot(field("hello")))
        engine.type([typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("hello")))
        tally.add(engine.snapshot(field("")))          // the follow-up read
        engine.type(typist.letters("yo"), into: &tally)
        tally.add(engine.snapshot(field("yo")))
        #expect(tally.deleted == 0 && tally.chars == CharCounts(latin: 7))
    }

    @Test func returnInAMultiLineEditorDoesNotHideLaterDeletions() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("abc")))
        engine.type([typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("abc\n")))
        engine.type(typist.letters("x"), into: &tally)
        tally.add(engine.snapshot(field("abc\nx")))
        // Select the tail with the mouse and type over it: a real replacement (c and x; the newline is whitespace).
        engine.type(typist.letters("y"), into: &tally)
        tally.add(engine.snapshot(field("aby")))
        #expect(tally.deleted == 2)
    }

    @Test func longAfterReturnAReplacementIsADeletionAgain() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hello")))
        engine.type([typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("hello")))
        typist.time += 60
        // A minute later the word is selected with the mouse and typed over.
        engine.type(typist.letters("yo"), into: &tally)
        tally.add(engine.snapshot(field("yo")))
        #expect(tally.chars == CharCounts(latin: 1) && tally.deleted == 4)
    }

    @Test func correctedThenSentBeforeAnySnapshot() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("abc") + [typist.backspace(), typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("")))
        #expect(tally.chars == CharCounts(latin: 3) && tally.deleted == 1 && tally.estimated == 3)
    }

    @Test func pinyinSyllableEstimateDoesNotInventCorrections() {
        // Three syllables arrive as a two-character word, then one older character is deleted.
        var engine = CaptureEngine()
        var typist = Typist(source: pinyinSource), tally = Tally()
        tally.add(engine.focusChanged(to: field("旧")))
        engine.type(typist.letters("xianzai") + [typist.space(), typist.backspace(), typist.backspace(), typist.backspace()], into: &tally)
        tally.add(engine.snapshot(field("")))
        #expect(tally.estimated == 0)
    }

    @Test func selectAllThenTypingStillCountsAsDeletion() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hello")))
        engine.type([typist.event(0, .command)] + typist.letters("y"), into: &tally)
        tally.add(engine.snapshot(field("y")))
        #expect(tally.deleted == 5 && tally.chars == CharCounts(latin: 1))
    }

    @Test func sentBeforeAnySnapshotLeavingAnEmptyLine() {
        // Seen live: the editor keeps a lone line break after sending.
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("abc") + [typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("\n")))
        #expect(tally.chars == CharCounts(latin: 3) && tally.estimated == 3 && tally.deleted == 0)
    }

    @Test func typedLineThenReturnInAnEditorIsExact() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("abc") + [typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("abc\n")))
        #expect(tally.chars == CharCounts(latin: 3) && tally.estimated == 0)
    }

    @Test func typedAndSentBeforeAnySnapshot() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("ok") + [typist.returnKey()], into: &tally)
        tally.add(engine.snapshot(field("")))
        #expect(tally.chars == CharCounts(latin: 2) && tally.estimated == 2)
    }

    @Test func acceptedCompletionIsInsertedNotTyped() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("pr"), into: &tally)
        tally.add(engine.snapshot(field("pr")))
        engine.type([typist.tab()], into: &tally)
        tally.add(engine.snapshot(field("print(value)")))
        #expect(tally.chars == CharCounts(latin: 2))
        #expect(tally.inserted == 10)
    }

    @Test func pasteIsCountedButNeverStored() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type([typist.paste()], into: &tally)
        tally.add(engine.snapshot(field("secret-token")))
        #expect(tally.chars.total == 0 && tally.pasted == 12)
        #expect(tally.content.isEmpty)
    }

    @Test func typingMixedWithAPasteIsNotStoredAsText() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        engine.type(typist.letters("id") + [typist.paste()], into: &tally)
        tally.add(engine.snapshot(field("idABC")))
        #expect(tally.chars.total + tally.pasted == 5)
        #expect(tally.content.allSatisfy { $0.inserted.isEmpty })
    }

    @Test func undoIsIgnored() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        tally.add(engine.focusChanged(to: field("hello world")))
        engine.type([typist.undo()], into: &tally)
        tally.add(engine.snapshot(field("hello")))
        #expect(tally.deleted == 0 && tally.chars.total == 0)
    }

    @Test func secureFieldRecordsNoCharacters() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        engine.type(typist.letters("hunter"), into: &tally)
        tally.add(engine.snapshot(.secure))
        tally.add(engine.flush())
        #expect(tally.chars.total == 0 && tally.content.isEmpty)
    }

    @Test func changesWithoutKeysAreIgnored() {
        var engine = CaptureEngine()
        var tally = Tally()
        tally.add(engine.focusChanged(to: field("")))
        tally.add(engine.snapshot(field("filled in by the app")))
        #expect(tally.chars.total == 0 && tally.inserted == 0)
    }

    @Test func newElementWithoutBaselineFallsBackToEstimate() {
        var engine = CaptureEngine()
        var typist = Typist(), tally = Tally()
        engine.type(typist.letters("abc"), into: &tally)
        tally.add(engine.snapshot(field("xyzabc", id: "other")))
        #expect(tally.chars == CharCounts(latin: 3) && tally.estimated == 3)
    }

    @Test func activeTimeIgnoresLongGaps() {
        var engine = CaptureEngine(preciseEnabled: false)
        var typist = Typist()
        var active = 0
        for e in typist.letters("ab") { active += engine.key(e).stats.reduce(0) { $0 + $1.activeMs } }
        typist.time += 60
        for e in typist.letters("cd") { active += engine.key(e).stats.reduce(0) { $0 + $1.activeMs } }
        #expect(active == 400)
    }
}
