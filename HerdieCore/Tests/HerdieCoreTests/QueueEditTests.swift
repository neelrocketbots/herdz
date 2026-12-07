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

@Test func recordedQueuedScreenAllowsEdit() throws {
    let s = ClaudeScreen.parse(try Fixture.text("screen-queued.txt"))
    #expect(QueueEdit.canStart(working: true, screen: s))
    #expect(!QueueEdit.queuedOnMacToo(screen: s, phoneQueued: 1))
    #expect(QueueEdit.queuedOnMacToo(screen: s, phoneQueued: 0))
    let up = ClaudeScreen.parse(try Fixture.text("screen-queued-up.txt"))
    #expect(QueueEdit.classify(input: up.input, queued: ["after that, say bye"], history: nil) == .queue("after that, say bye"))
}

@Test func pulledTextIsTheQueueHistoryOrUnknown() {
    let q = ["after that, say bye"]
    #expect(QueueEdit.classify(input: #"<hc from="t4r">after that, say bye</hc>"#, queued: q, history: nil) == .queue("after that, say bye"))
    #expect(QueueEdit.classify(input: "one\ntwo", queued: ["one", "two"], history: nil) == .queue("one\ntwo"))
    // A long message wraps on screen: the read has line breaks the message didn't.
    #expect(QueueEdit.classify(input: "after that,\nsay bye", queued: q, history: nil) == .queue("after that,\nsay bye"))
    #expect(QueueEdit.classify(input: "earlier prompt", queued: q, history: #"<hc from="t1">earlier prompt</hc>"#) == .history)
    #expect(QueueEdit.classify(input: "someone typing", queued: q, history: "earlier prompt") == .unknown)
    #expect(QueueEdit.classify(input: "", queued: q, history: nil) == .nothing)
    #expect(QueueEdit.classify(input: nil, queued: q, history: nil) == .nothing)
}

@Test func mergePutsTheQueuedTextFirst() {
    #expect(QueueEdit.merge(queued: "a", draft: "") == "a")
    #expect(QueueEdit.merge(queued: "a", draft: "b") == "a\nb")
}

/// Spike: ctrl+u deletes the line, then the newline: 2n-1 presses clear n lines; 2n is safe.
@Test func clearKeysCoverEveryLine() {
    #expect(QueueEdit.clearKeys(lines: 1) == ["ctrl+u", "ctrl+u"])
    #expect(QueueEdit.clearKeys(lines: 3) == Array(repeating: "ctrl+u", count: 6))
    #expect(QueueEdit.clearKeys(lines: 0) == ["ctrl+u", "ctrl+u"])
    #expect(QueueEdit.clearKeys(for: "a\nb") == Array(repeating: "ctrl+u", count: 4))
}

@Test func liveStatusComesFromTerminalGet() throws {
    let t = try JSONValue(parsing: #"{"address":"t1","status_ms":1700,"status":{"state":"blocked","msg":"x"}}"#)
    #expect(LiveStatus(terminal: t) == LiveStatus(state: "blocked", statusMs: 1700))
    #expect(LiveStatus(terminal: t).isBlocked)
    #expect(!LiveStatus(state: "working", statusMs: 1).isBlocked)
    #expect(TerminalCalls.get("t9") == RPCCall("terminal.get", ["terminal": .string("t9")]))
}

/// A key goes only while `terminal.get` still says what it said at the read, and says it in full.
@Test func pressableOnlyWithAKnownUnchangedUnblockedStatus() {
    let read = LiveStatus(state: "working", statusMs: 7)
    #expect(read.canPress(since: read))
    #expect(!LiveStatus(state: "working", statusMs: 8).canPress(since: read))
    #expect(!LiveStatus(state: "blocked", statusMs: 7).canPress(since: LiveStatus(state: "blocked", statusMs: 7)))
    #expect(!LiveStatus(state: nil, statusMs: 7).canPress(since: LiveStatus(state: nil, statusMs: 7)))
    #expect(!LiveStatus(state: "working", statusMs: nil).canPress(since: LiveStatus(state: "working", statusMs: nil)))
    #expect(!LiveStatus(terminal: .object([:])).canPress(since: LiveStatus(terminal: .object([:]))))
}
