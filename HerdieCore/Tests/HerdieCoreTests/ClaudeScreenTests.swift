import Foundation
import Testing
@testable import HerdieCore

let rule = String(repeating: "─", count: 120)
/// A Claude Code screen: conversation lines, the input box, and status lines, as hc renders it.
func claudeScreen(_ input: [String], above: [String] = []) -> String {
    let box = input.enumerated().map { $0.offset == 0 ? "❯\u{a0}" + $0.element : "  " + $0.element }
    return (above + ["", rule] + box + [rule, "  _bench  ⏇ main", "  Opus 5.5 · medium   ctx ━━──────── 19%"]).joined(separator: "\n")
}

@Test func emptyInputIsEmptyNotMissing() {
    let s = ClaudeScreen.parse(claudeScreen([""]))
    #expect(s.input == "")
    #expect(s.hint == nil)
    #expect(!s.hasDialog)
}

@Test func typedOrGhostTextIsTheInput() {
    #expect(ClaudeScreen.parse(claudeScreen(["run the same sleep loop to 20 again"])).input == "run the same sleep loop to 20 again")
}

@Test func multiLineInputKeepsItsLines() {
    #expect(ClaudeScreen.parse(claudeScreen(["line one", "line two"])).input == "line one\nline two")
}

@Test func staticPlaceholdersAreHintsNotText() {
    let tryIt = ClaudeScreen.parse(claudeScreen([#"Try "how do I log an error?""#]))
    #expect(tryIt.input == "")
    #expect(tryIt.hint == .example)
    let queued = ClaudeScreen.parse(claudeScreen(["Press up to edit queued messages"]))
    #expect(queued.hint == .editQueued)
    #expect(queued.hasQueue)
}

@Test func queuedMessagesAboveTheBoxAreCounted() {
    let s = ClaudeScreen.parse(claudeScreen([""], above: [
        #"❯ <hc from="t4r">after that, say bye</hc>"#, "  ⎿  Queued · ctrl+enter to send now",
        "✶ Shenaniganing… (7s · ↓ 131 tokens)",
    ]))
    #expect(s.queuedCount == 1)
    #expect(s.hasQueue)
    #expect(s.input == "")        // the queued line is not the input: it isn't between the rules
}

@Test func noInputBoxIsADialog() {
    let text = ["", " Usage", "", "  Total cost:  $0.42", "  Esc to cancel", "", "  status line"].joined(separator: "\n")
    let s = ClaudeScreen.parse(text)
    #expect(s.input == nil)
    #expect(s.hasDialog)
    #expect(s.dialog?.contains("  Total cost:  $0.42") == true)
}

@Test func pickerCursorBetweenRulesIsNotAnInput() {
    let s = ClaudeScreen.parse(["", rule, "❯ 1. Default (recommended)", "  2. Opus", rule, "Enter to confirm · Esc to exit"].joined(separator: "\n"))
    #expect(s.input == nil)
    #expect(s.hasDialog)
}

@Test func blankScreenIsNeitherInputNorDialog() {
    let s = ClaudeScreen.parse("\n\n   \n")
    #expect(s.input == nil)
    #expect(!s.hasDialog)
}

@Test func recordedScreensParse() throws {
    #expect(ClaudeScreen.parse(try Fixture.text("screen-empty.txt")).input == "")
    #expect(ClaudeScreen.parse(try Fixture.text("screen-try.txt")).hint == .example)
    #expect(ClaudeScreen.parse(try Fixture.text("screen-queued.txt")).hasQueue)
    let up = ClaudeScreen.parse(try Fixture.text("screen-queued-up.txt"))
    #expect(up.input == #"<hc from="t4r">after that, say bye</hc>"#)
    #expect(ClaudeScreen.parse(try Fixture.text("screen-multiline.txt")).input == "line one\nline two")
    let lastLine = [
        "cost": "Turn off MCP servers", "model": "Enter to save", "status": "Auto mode server:  Enabled",
        "resume": "ctrl+r to rename", "help": "For more help", "config": "Editor mode",
        "usage": "claude.ai Linear", "permissions": "Add a new rule",
    ]
    for name in ["cost", "model", "status", "resume", "help", "config", "usage", "permissions"] {     // the ones Task 0 found to be dialogs
        let s = ClaudeScreen.parse(try Fixture.text("screen-dialog-\(name).txt"))
        #expect(s.hasDialog, "\(name)")
        #expect(s.input == nil, "\(name)")
        #expect(s.dialog?.isEmpty == false, "\(name)")
        #expect(s.dialog?.contains { $0.contains(lastLine[name] ?? "?") } == true, "\(name)")
    }
}

@Test func aLongDraftIsStillTheInputNotADialog() {
    let draft = (1...11).map { "draft line \($0)" }
    let s = ClaudeScreen.parse(claudeScreen(draft) + "\n\n\n")
    #expect(s.input == draft.joined(separator: "\n"))
    #expect(!s.hasDialog)
}

@Test func ansiAndTrailingBlankLinesAreIgnored() {
    let s = ClaudeScreen.parse("\u{1b}[2m" + claudeScreen(["hi"]) + "\u{1b}[0m\n\n\n")
    #expect(s.input == "hi")
}

@Test func recordedContextAndSuggestionScreens() throws {
    let ctx = ClaudeScreen.parse(try Fixture.text("screen-dialog-context.txt"))
    #expect(ctx.input == "")
    #expect(!ctx.hasDialog)
    #expect(ClaudeScreen.parse(try Fixture.text("screen-suggestion.txt")).input == "/help")
}

@Test func aFortyLineDraftOnATallScreenIsTheInput() {
    let draft = (1...40).map { "draft line \($0)" }
    let above = (1..<4).map { "conversation \($0)" }
    let screen = claudeScreen(draft, above: above)
    #expect(ClaudeScreen.parse(screen).input == draft.joined(separator: "\n"))
    #expect(!ClaudeScreen.parse(screen).hasDialog)
}

@Test func aNumberedDraftIsNotAPicker() {
    #expect(ClaudeScreen.parse(claudeScreen(["1. buy milk"])).input == "1. buy milk")
    #expect(ClaudeScreen.parse(claudeScreen(["1. buy milk", "2. eggs"])).input == "1. buy milk\n2. eggs")
    let picker = ["", rule, "❯ 1. Default", "  2. Opus", rule, "Enter to confirm"].joined(separator: "\n")
    #expect(ClaudeScreen.parse(picker).input == nil)
    let single = ["", rule, "❯ 1. Yes", rule, "Esc to exit"].joined(separator: "\n")
    #expect(ClaudeScreen.parse(single).hasDialog)
}

@Test func aTypedTryDraftWithInnerQuotesIsText() {
    #expect(ClaudeScreen.parse(claudeScreen([#"Try "a" and "b""#])).input == #"Try "a" and "b""#)
    #expect(ClaudeScreen.parse(claudeScreen([#"Try "how?""#])).hint == .example)
}
