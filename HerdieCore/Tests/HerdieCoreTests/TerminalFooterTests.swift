import Testing
@testable import HerdieCore

@Test func footerKeepsTheLastLinesAsShown() {
    let screen = (1...20).map { "row \($0)" }.joined(separator: "\n")
        + "\n\u{1B}[2m────────\u{1B}[0m\n❯ \n────────\n  Opus 5.5 · 15% context\n  ⏵⏵ auto mode on (shift+tab to cycle)\n\n\n"
    let lines = TerminalFooter.lines(screen, count: 6)
    #expect(lines == ["row 20", "────────", "❯", "────────", "  Opus 5.5 · 15% context", "  ⏵⏵ auto mode on (shift+tab to cycle)"])
}

@Test func footerKeepsBlankLinesBetweenRowsAndCopesWithShortScreens() {
    #expect(TerminalFooter.lines("a\n\nb\n") == ["a", "", "b"])
    #expect(TerminalFooter.lines("") == [])
    #expect(TerminalFooter.lines("\u{1B}[31m\u{1B}[0m\n \n") == [])
}

@Test func screenTextStripsColour() {
    #expect(ScreenText.stripANSI("\u{1B}[1;32mok\u{1B}[0m done") == "ok done")
    #expect(ScreenText.stripANSI("abc\u{1B}]0;never ends") == "abc")
}
