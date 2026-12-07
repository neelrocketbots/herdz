import Testing
@testable import HerdieCore

@Test func toolStateInWords() {
    let open = ToolCall(id: "t", name: "Bash", input: .object([:]), result: nil)
    #expect(ToolSummary.spokenState(open, agentWorking: true) == "Running")
    #expect(ToolSummary.spokenState(open, agentWorking: false) == "No result")
    var failed = open; failed.result = ToolResult(text: "denied", isError: true)
    #expect(ToolSummary.spokenState(failed, agentWorking: true) == "Failed")
    var done = open; done.result = ToolResult(text: "ok", isError: false)
    #expect(ToolSummary.spokenState(done, agentWorking: false) == "Done")
}

@Test func callAwaitingApprovalIsWaitingNotInterrupted() {
    let open = ToolCall(id: "t", name: "Bash", input: .object([:]), result: nil)
    #expect(ToolState(open, agentWorking: false, awaitingApproval: true) == .waitingForYou)
    #expect(ToolSummary.spokenState(open, agentWorking: false, awaitingApproval: true) == "Waiting for you")
    // Once answered, the result wins.
    var done = open; done.result = ToolResult(text: "ok", isError: false)
    #expect(ToolState(done, agentWorking: false, awaitingApproval: true) == .done)
}

@Test func diffIsOneSpokenSummary() {
    let lines = [DiffLine(kind: .context, text: "a"), DiffLine(kind: .removed, text: "b"), DiffLine(kind: .added, text: "c"), DiffLine(kind: .added, text: "d")]
    #expect(ToolSummary.spokenDiff(lines) == "Diff, 1 line removed, 2 added")
}

@Test func collapsedSummarySkipsTheDiff() {
    let write = ToolCall(id: "t", name: "Write", input: .object(["file_path": .string("/r/a.txt"), "content": .string("1\n2\n3")]), result: nil)
    let collapsed = ToolSummary(write, includeDiff: false)
    #expect(collapsed.title == "Write a.txt")
    #expect(collapsed.target == "/r/a.txt")
    #expect(collapsed.diff.isEmpty)
    #expect(ToolSummary(write).diff.count == 3)
}
