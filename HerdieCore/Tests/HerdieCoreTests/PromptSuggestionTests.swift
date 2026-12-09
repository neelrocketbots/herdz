import Testing
@testable import HerdieCore

@Test func stableLineAfterAnEmptyStartIsASuggestion() {
    #expect(PromptSuggestion.pick(["", "run the tests", "run the tests"]) == "run the tests")
}

@Test func textAlreadyThereAtTurnEndIsNotASuggestion() {
    guard PromptSuggestion.requireEmptyFirst else { return }
    #expect(PromptSuggestion.pick(["typed on mac", "typed on mac", "typed on mac"]) == nil)
}

@Test func changingTextIsTypingNotASuggestion() {
    #expect(PromptSuggestion.pick(["", "fix", "fix the"]) == nil)
}

@Test func multiLineLongOrMissingInputsAreRejected() {
    #expect(PromptSuggestion.pick(["", "a\nb", "a\nb"]) == nil)
    let long = String(repeating: "x", count: PromptSuggestion.maxLength + 1)
    #expect(PromptSuggestion.pick(["", long, long]) == nil)
    #expect(PromptSuggestion.pick([nil, nil, nil]) == nil)
    #expect(PromptSuggestion.pick(["", "", ""]) == nil)
}

@Test func readsLandAtTheSpikeOffsetsThenLookLater() {
    // 0.3, 2 and 3.5 s as measured; then 5.5 and 8 s for a ghost that comes late.
    #expect(PromptSuggestion.reads == [.milliseconds(300), .milliseconds(1700), .milliseconds(1500), .milliseconds(2000), .milliseconds(2500)])
}

@Test func aLateGhostCountsOnlyWhenItAppearsFromEmpty() {
    #expect(PromptSuggestion.pick(["", "", "", "commit this", "commit this"]) == "commit this")
    // Text that grew there (typing) is not a ghost, however long it then sits.
    #expect(PromptSuggestion.pick(["", "", "fix", "fix it", "fix it"]) == nil)
    #expect(PromptSuggestion.pick(["", "a", "b", "b", "b"]) == nil)
}

@Test func aFoundSuggestionNeedsNoMoreReads() {
    #expect(PromptSuggestion.pick(["", "go on", "go on"]) == "go on")
    #expect(PromptSuggestion.pick(["", "", "go on"]) == nil)
}

@Test func staticHintIsEmptyNotASuggestion() {
    let rule = String(repeating: "─", count: 120)
    let screen = ["", rule, "❯\u{a0}Try \"x\"", rule, "  status"].joined(separator: "\n")
    let input = ClaudeScreen.parse(screen).input
    #expect(input == "")
    #expect(PromptSuggestion.pick([input, input, input]) == nil)
}
