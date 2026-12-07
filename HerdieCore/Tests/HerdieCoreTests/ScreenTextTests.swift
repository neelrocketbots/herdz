import Testing
@testable import HerdieCore

struct ScreenTextTests {
    @Test func stripsColourAndCursorSequences() {
        #expect(ScreenText.stripANSI("\u{1B}[1;32mok\u{1B}[0m done") == "ok done")
        #expect(ScreenText.stripANSI("\u{1B}[2K\u{1B}[1Gprompt %") == "prompt %")
        #expect(ScreenText.stripANSI("\u{9B}31mred") == "red")   // 8-bit CSI
    }

    @Test func stripsOSCTitlesAndHyperlinks() {
        #expect(ScreenText.stripANSI("\u{1B}]0;my title\u{07}prompt %") == "prompt %")
        #expect(ScreenText.stripANSI("\u{1B}]8;;https://x.dev\u{1B}\\link\u{1B}]8;;\u{1B}\\ after") == "link after")
        #expect(ScreenText.stripANSI("\u{1B}P1$r0m\u{1B}\\x") == "x")   // DCS
    }

    @Test func stripsCharsetAndSingleCharEscapes() {
        #expect(ScreenText.stripANSI("\u{1B}(Bplain\u{1B}=") == "plain")
        #expect(ScreenText.stripANSI("a\u{1B}7b\u{1B}8c") == "abc")
    }

    @Test func carriageReturnsBecomeNewlinesAndControlsDrop() {
        #expect(ScreenText.stripANSI("a\r\nb\rc") == "a\nb\nc")
        #expect(ScreenText.stripANSI("a\u{07}b\u{08}c\u{7F}d\te") == "abcd\te")
    }

    @Test func unterminatedSequencesAtTheEndAreDropped() {
        #expect(ScreenText.stripANSI("abc\u{1B}[3") == "abc")
        #expect(ScreenText.stripANSI("abc\u{1B}") == "abc")
        #expect(ScreenText.stripANSI("abc\u{1B}]0;never ends") == "abc")
    }

    @Test func unicodeIsUntouched() {
        let s = "❯ héllo 🐑 ──── ⏵⏵ auto mode"
        #expect(ScreenText.stripANSI(s) == s)
    }

    @Test func linesTrimTrailingSpaceAndTrailingBlankLines() {
        #expect(ScreenText.lines("$ ls   \nREADME.md\n\n  \nsrc\n\n\n") == ["$ ls", "README.md", "", "", "src"])
        #expect(ScreenText.lines("") == [])
        #expect(ScreenText.lines("\n\n") == [])
    }

    @Test func previewKeepsTheLastNonBlankLines() {
        let text = (1...12).map { "line \($0)" }.joined(separator: "\n\n") + "\n   \n"
        #expect(ScreenText.preview(text) == (5...12).map { "line \($0)" })
        #expect(ScreenText.preview(text, maxLines: 2) == ["line 11", "line 12"])
        #expect(ScreenText.preview("\u{1B}[32m  ready\u{1B}[0m  ") == ["  ready"])
        #expect(ScreenText.preview("") == [])
    }

    // Review Focus 4: a large history read stays fast.
    @Test func megabyteScreenIsFast() {
        let big = String(repeating: "\u{1B}[31mx\u{1B}[0m \u{1B}]0;t\u{07}\n", count: 60_000)
        let clock = ContinuousClock()
        var out: [String] = []
        let elapsed = clock.measure { out = ScreenText.lines(big) }
        #expect(elapsed < .seconds(2))
        #expect(out.count == 60_000)
        #expect(out.first == "x")
    }
}
