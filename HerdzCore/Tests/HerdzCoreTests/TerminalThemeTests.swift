import Testing
@testable import HerdzCore

@Test func everyThemeTextColourIsReadable() {
    for theme in TerminalTheme.all {
        for colour in theme.textColours {
            #expect(Contrast.ratio(colour, theme.background) >= 4.5, "\(theme.id) \(String(colour, radix: 16))")
        }
    }
}

@Test func themesAreUniqueAndHerdzIsTodaysLook() {
    #expect(Set(TerminalTheme.all.map(\.id)).count == TerminalTheme.all.count)
    #expect(TerminalTheme.all.first == .herdz)
    #expect(TerminalTheme.herdz.background == Palette.codeBackground)
    #expect(TerminalTheme.herdz.comment == Palette.codeComment)
    #expect(TerminalTheme.all.filter(\.isLight).map(\.id) == ["github-light"])
}

@Test func unknownThemeFallsBackToHerdz() {
    #expect(TerminalTheme.named("dracula") == .dracula)
    #expect(TerminalTheme.named("gone") == .herdz)
}
