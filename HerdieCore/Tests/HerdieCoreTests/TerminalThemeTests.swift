import Testing
@testable import HerdieCore

@Test func everyThemeTextColourIsReadable() {
    for theme in TerminalTheme.all {
        for colour in theme.textColours {
            #expect(Contrast.ratio(colour, theme.background) >= 4.5, "\(theme.id) \(String(colour, radix: 16))")
        }
    }
}

@Test func themesAreUniqueAndHerdieIsTodaysLook() {
    #expect(Set(TerminalTheme.all.map(\.id)).count == TerminalTheme.all.count)
    #expect(TerminalTheme.all.first == .herdie)
    #expect(TerminalTheme.herdie.background == Palette.codeBackground)
    #expect(TerminalTheme.herdie.comment == Palette.codeComment)
    #expect(TerminalTheme.all.filter(\.isLight).map(\.id) == ["github-light"])
}

@Test func unknownThemeFallsBackToHerdie() {
    #expect(TerminalTheme.named("dracula") == .dracula)
    #expect(TerminalTheme.named("gone") == .herdie)
}
