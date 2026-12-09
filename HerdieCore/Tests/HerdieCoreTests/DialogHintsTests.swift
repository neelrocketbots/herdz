import Testing
@testable import HerdieCore

@Test func modelDialogAsksForDigitsAndS() {
    let lines = [
        " Select model",
        " Your pick is the default for new sessions. For other models, use --model.",
        "",
        " ❯ 1. Default (recommended) ✔  Opus 5.5 · Best for everyday",
        "   2. Opus 5.5                  For complex work",
        "   3. Fable 5.2                 For your toughest challenges",
        "   ▸  More models",
        "",
        " ↑/↓ to navigate · s to use this session only · Enter to save · Esc to cancel",
    ]
    #expect(DialogHints.keys(in: lines) == ["s", "1", "2", "3"])
}

@Test func noHintsNoKeys() {
    #expect(DialogHints.keys(in: [" Usage", "  Total cost:  $0.42", "  Esc to cancel"]).isEmpty)
    // A year or a version in prose isn't an option.
    #expect(DialogHints.keys(in: ["Released in 2025. 3 files changed"]).isEmpty)
    // Letters only from a hint segment, once each.
    #expect(DialogHints.keys(in: ["y to confirm · n to cancel", "y to confirm"]) == ["y", "n"])
}
