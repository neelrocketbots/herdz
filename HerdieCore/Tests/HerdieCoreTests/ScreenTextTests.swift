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

    @Test func escapesWithIntermediatesAreSkippedWhole() {
        #expect(ScreenText.stripANSI("a\u{1B} Fb") == "ab")          // S7C1T
        #expect(ScreenText.stripANSI("a\u{1B}#8b") == "ab")          // DECALN
        #expect(ScreenText.stripANSI("a\u{1B}%Gb") == "ab")          // UTF-8 select
        #expect(ScreenText.stripANSI("a\u{1B}$)Bb") == "ab")         // two intermediates
    }

    @Test func eightBitStringsAreSkipped() {
        #expect(ScreenText.stripANSI("\u{9D}0;title\u{07}x") == "x")     // 8-bit OSC
        #expect(ScreenText.stripANSI("\u{90}1$r0m\u{9C}x") == "x")       // 8-bit DCS
        #expect(ScreenText.stripANSI("\u{9F}app\u{1B}\\x") == "x")       // 8-bit APC
    }

    @Test func brokenSequencesDoNotSwallowLaterText() {
        // A CSI ends at a byte that can't be in one; that byte is kept.
        #expect(ScreenText.stripANSI("a\u{1B}[3\nnext line") == "a\nnext line")
        #expect(ScreenText.stripANSI("a\u{1B}[3\u{1B}[0mb") == "ab")
        // A string never spans a line, and a new ESC (other than ST) starts a new sequence.
        #expect(ScreenText.stripANSI("\u{1B}]0;title\nprompt %") == "\nprompt %")
        #expect(ScreenText.stripANSI("\u{1B}]0;title\u{1B}[1mbold") == "bold")
        // CAN and SUB cancel a sequence.
        #expect(ScreenText.stripANSI("a\u{1B}[3\u{18}b") == "ab")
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

@Test func anAgentCardShowsTheConversationNotTheFooter() throws {
    let text = try Fixture.text("screen-try.txt")
    let lines = ScreenText.agentPreview(text)
    #expect(lines.last?.contains("plan3d/work") == true, "\(lines)")                 // the last line above the input box
    #expect(!lines.contains { $0.contains("Opus 5.5 · medium") })        // not the status footer
    #expect(!lines.contains { $0.contains("auto mode on") })
    #expect(!lines.contains { $0.hasPrefix("─") })
    #expect(!lines.contains { $0.contains("/effort") })                  // a right-aligned hint
}

@Test func aBlockedAgentCardShowsTheQuestionAndEveryOption() throws {
    let lines = ScreenText.agentPreview(try Fixture.text("prompt-bash-perm2.txt"))
    #expect(lines.suffix(5).map { $0.trimmingCharacters(in: .whitespaces) }.first == "Do you want to proceed?")
    #expect(lines.last?.trimmingCharacters(in: .whitespaces) == "4. No")
    #expect(!lines.contains { $0.contains("Esc to cancel") })
    #expect(!lines.contains { $0.hasPrefix("╌") })
}

@Test func aScreenWithoutClaudesChromeIsTheShellPreview() {
    #expect(ScreenText.agentPreview("a\nb\n\nc\n") == ScreenText.preview("a\nb\n\nc\n"))
}
