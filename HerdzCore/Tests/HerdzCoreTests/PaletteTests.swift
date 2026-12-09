import Testing
@testable import HerdzCore

@Test func contrastMatchesKnownValues() {
    #expect(Contrast.ratio(0xFFFFFF, 0x000000) == 21)
    #expect(abs(Contrast.ratio(0xFFFFFF, 0x30D158) - 2.02) < 0.01)    // the audit's failing Yes button
}

@Test func approveControlsPassAA() {
    #expect(Contrast.ratio(Palette.allowText, Palette.allowFill) >= 4.5)
    #expect(Contrast.ratio(Palette.denyText, Palette.denyFill) >= 4.5)
    #expect(Contrast.ratio(Palette.needsYouText, Palette.needsYouFill) >= 4.5)
}

@Test func codeCommentsAndLineNumbersPassAA() {
    #expect(Contrast.ratio(Palette.codeComment, Palette.codeBackground) >= 4.5)
    #expect(Contrast.ratio(Palette.codeLineNumber, Palette.codeBackground) >= 4.5)
}

@Test func lineNumbersAndCommentsPassAAOnAMarkedLine() {
    #expect(Contrast.ratio(Palette.codeLineNumber, Palette.codeMarkedLine) >= 4.5)
    #expect(Contrast.ratio(Palette.codeComment, Palette.codeMarkedLine) >= 4.5)
}

@Test func inksPassAAOnEveryBackground() {
    for ink in Palette.inks {
        for bg in Palette.darkBackgrounds {
            #expect(Contrast.ratio(ink.dark, bg) >= 4.5)
            #expect(Contrast.ratio(ink.darkHigh, bg) >= Contrast.ratio(ink.dark, bg))
        }
        for bg in Palette.lightBackgrounds {
            #expect(Contrast.ratio(ink.light, bg) >= 4.5)
            #expect(Contrast.ratio(ink.lightHigh, bg) >= 6.5)
        }
    }
}

@Test func inkPicksItsShade() {
    let ink = Palette.needsYou
    #expect(ink.rgb(dark: true, highContrast: false) == ink.dark)
    #expect(ink.rgb(dark: false, highContrast: false) == ink.light)
    #expect(ink.rgb(dark: true, highContrast: true) == ink.darkHigh)
    #expect(ink.rgb(dark: false, highContrast: true) == ink.lightHigh)
}

@Test func accentFillCarriesWhiteAndStandsOffTheBackground() {
    for fill in [Palette.accentFill.dark, Palette.accentFill.light] {
        #expect(Contrast.ratio(Palette.accentFillText, fill) >= 4.5)
    }
    // A control's shape against what it sits on: WCAG non-text contrast.
    #expect(Contrast.ratio(Palette.accentFill.dark, Palette.chatBackgroundDark) >= 3)
    #expect(Contrast.ratio(Palette.accentFill.light, 0xFFFFFF) >= 3)
}

@Test func yourBubbleTextPassesAA() {
    #expect(Contrast.ratio(Palette.userBubbleText.dark, Palette.userBubble.dark) >= 7)
    #expect(Contrast.ratio(Palette.userBubbleText.light, Palette.userBubble.light) >= 7)
}
