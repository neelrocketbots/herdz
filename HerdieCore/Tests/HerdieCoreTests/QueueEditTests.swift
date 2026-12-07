import Testing
@testable import HerdieCore

private let queuedLine = "  ⎿  Queued · ctrl+enter to send now"

@Test func editStartsOnlyWithAQueueAndAnEmptyMacInput() {
    let queued = ClaudeScreen.parse(claudeScreen(["Press up to edit queued messages"]))
    #expect(QueueEdit.canStart(working: true, screen: queued))
    #expect(!QueueEdit.canStart(working: false, screen: queued))
    #expect(!QueueEdit.canStart(working: true, screen: ClaudeScreen.parse(claudeScreen([""]))))                        // no queue
    #expect(!QueueEdit.canStart(working: true, screen: ClaudeScreen.parse(claudeScreen(["typing"], above: [queuedLine])))) // Mac has text
    #expect(!QueueEdit.canStart(working: true, screen: ClaudeScreen.parse([queuedLine, "", "  Esc to cancel"].joined(separator: "\n")))) // no input box
}

@Test func recordedQueuedScreenAllowsEditAndSendNow() throws {
    let s = ClaudeScreen.parse(try Fixture.text("screen-queued.txt"))
    #expect(QueueEdit.canStart(working: true, screen: s))
    #expect(QueueEdit.canSendNow(working: true, screen: s))
    let up = ClaudeScreen.parse(try Fixture.text("screen-queued-up.txt"))
    #expect(QueueEdit.outcome(input: up.input, stillWorking: true, delivered: false) == .edit("after that, say bye"))
}

@Test func outcomeStripsEnvelopesAndSpotsTheRace() {
    #expect(QueueEdit.outcome(input: #"<hc from="t4r">after that, say bye</hc>"#, stillWorking: true, delivered: false) == .edit("after that, say bye"))
    #expect(QueueEdit.outcome(input: #"<hc from="t4r">one</hc>"# + "\n" + #"<hc from="t4r">two</hc>"#, stillWorking: true, delivered: false) == .edit("one\ntwo"))
    #expect(QueueEdit.outcome(input: "after that, say bye", stillWorking: false, delivered: false) == .alreadySent)   // Up recalled history
    #expect(QueueEdit.outcome(input: "after that, say bye", stillWorking: true, delivered: true) == .alreadySent)
    #expect(QueueEdit.outcome(input: "", stillWorking: true, delivered: false) == .nothing)
    #expect(QueueEdit.outcome(input: nil, stillWorking: true, delivered: false) == .nothing)
}

@Test func mergePutsTheQueuedTextFirst() {
    #expect(QueueEdit.merge(queued: "a", draft: "") == "a")
    #expect(QueueEdit.merge(queued: "a", draft: "b") == "a\nb")
}

@Test func sendNowNeedsAQueueAnEmptyInputWhileWorking() {
    let queued = ClaudeScreen.parse(claudeScreen([""], above: [queuedLine]))
    #expect(QueueEdit.canSendNow(working: true, screen: queued))
    #expect(!QueueEdit.canSendNow(working: false, screen: queued))
    #expect(!QueueEdit.canSendNow(working: true, screen: ClaudeScreen.parse(claudeScreen([""]))))
    // ctrl+enter with a Mac draft would send that draft instead.
    #expect(!QueueEdit.canSendNow(working: true, screen: ClaudeScreen.parse(claudeScreen(["typing"], above: [queuedLine]))))
}

/// Spike: ctrl+u deletes the line, then the newline: 2n-1 presses clear n lines; 2n is safe.
@Test func clearKeysCoverEveryLine() {
    #expect(QueueEdit.clearKeys(lines: 1) == ["ctrl+u", "ctrl+u"])
    #expect(QueueEdit.clearKeys(lines: 3) == Array(repeating: "ctrl+u", count: 6))
    #expect(QueueEdit.clearKeys(lines: 0) == ["ctrl+u", "ctrl+u"])
    #expect(QueueEdit.clearKeys(for: "a\nb") == Array(repeating: "ctrl+u", count: 4))
    #expect(QueueEdit.sendNowKeys == ["ctrl+enter"])
}
