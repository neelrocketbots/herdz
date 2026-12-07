import Testing
@testable import HerdieCore

private func call(_ name: String, _ input: [String: JSONValue]) -> ToolCall {
    ToolCall(id: "t", name: name, input: .object(input), result: nil)
}

@Test func bashPromptAsksToRunTheWholeCommand() {
    let command = "rm -rf build dist .cache &&\n  git clean -fdx &&\n  npm ci"
    let p = ApprovalPrompt(pending: call("Bash", ["command": .string(command)]))
    #expect(p.status == .ready)
    #expect(p.question == "Run this command?")
    #expect(p.tool == "Bash")
    #expect(p.target == command)          // never truncated
    #expect(p.decisions == [.yes, .no])
    #expect(p.spokenDiffStats == nil)
}

@Test func editPromptCountsItsDiff() {
    let p = ApprovalPrompt(pending: call("Edit", [
        "file_path": .string("/r/ReplyBox.vue"), "old_string": .string("a\nb"), "new_string": .string("a\nc\nd"),
    ]))
    #expect(p.question == "Edit ReplyBox.vue?")
    #expect(p.target == "/r/ReplyBox.vue")
    #expect(p.added == 2)
    #expect(p.removed == 1)
    #expect(p.spokenDiffStats == "2 lines added, 1 removed")
}

@Test func otherToolsAreAskedByTitle() {
    #expect(ApprovalPrompt(pending: call("WebFetch", ["url": .string("https://herdr.dev")])).question == "Use WebFetch?")
    #expect(ApprovalPrompt(pending: call("Read", ["file_path": .string("/r/a.swift")])).question == "Read a.swift?")
}

@Test func unknownPromptOffersOnlyDeny() {
    let p = ApprovalPrompt(pending: nil)
    #expect(p.status == .unreadable)
    #expect(p.question == "Couldn't read this prompt")
    #expect(p.decisions == [.no])
}

@Test func readingPromptOffersNothingYet() {
    let p = ApprovalPrompt(pending: nil, isReading: true)
    #expect(p.status == .reading)
    #expect(p.question == "Reading the prompt…")
    #expect(p.decisions.isEmpty)
    // A known request wins over the reading flag.
    #expect(ApprovalPrompt(pending: call("Bash", ["command": .string("ls")]), isReading: true).status == .ready)
}

@Test func decisionLabelsMatchTheMockup() {
    #expect(ApprovalPrompt.label(.yes) == "Allow")
    #expect(ApprovalPrompt.label(.no) == "Deny")
}

@Test func longOrDiffedRequestsOpenLarge() {
    let short = ApprovalPrompt(pending: call("Bash", ["command": .string("ls -la")]))
    #expect(!short.opensLarge(accessibilitySize: false))
    #expect(short.opensLarge(accessibilitySize: true))
    let twoLines = ApprovalPrompt(pending: call("Bash", ["command": .string("cd r\nls")]))
    #expect(!twoLines.opensLarge(accessibilitySize: false))
    let threeLines = ApprovalPrompt(pending: call("Bash", ["command": .string("cd r\nls\npwd")]))
    #expect(threeLines.opensLarge(accessibilitySize: false))
    let wide = ApprovalPrompt(pending: call("Bash", ["command": .string(String(repeating: "x", count: 121))]))
    #expect(wide.opensLarge(accessibilitySize: false))
    let write = ApprovalPrompt(pending: call("Write", ["file_path": .string("/r/a"), "content": .string("hi")]))
    #expect(write.opensLarge(accessibilitySize: false))
    #expect(!ApprovalPrompt(pending: nil).opensLarge(accessibilitySize: false))
}
