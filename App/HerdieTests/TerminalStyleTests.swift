import Testing
import SwiftUI
@testable import Herdie
@testable import HerdieCore

@Test func themeColoursMapTokenKinds() {
    let t = TerminalTheme.dracula
    #expect(t.color(.keyword) == Color(rgb: t.keyword))
    #expect(t.color(.plain) == Color(rgb: t.foreground))
    #expect(t.color(.comment) == Color(rgb: t.comment))
}

@MainActor @Test func fontFamiliesAreMonospacedSystemFonts() {
    let families = TerminalFonts.families()
    #expect(families.contains("Menlo"))
    #expect(families.contains("Courier New"))
    #expect(!families.contains("Helvetica"))
    #expect(families == families.sorted())
}

@Test func herdieThemeKeepsTodaysCodeColours() {
    #expect(TerminalTheme.herdie.color(.keyword) == Color(rgb: 0xC792EA))
    #expect(TerminalTheme.herdie.color(.string) == Color(rgb: 0x7BE3B6))
}

@MainActor @Test func missingFontFamilyFallsBackToMonospacedSystem() {
    #expect(TerminalFonts.font(family: "No Such Font", size: 12) == .system(size: 12, design: .monospaced))
    #expect(TerminalFonts.font(family: "", size: 12) == .system(size: 12, design: .monospaced))
}
