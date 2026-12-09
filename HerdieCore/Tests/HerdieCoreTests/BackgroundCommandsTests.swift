import Testing
@testable import HerdieCore

private func bash(_ id: String, _ command: String, background: Bool = true, description: String? = nil, result: String?) -> TranscriptRecord {
    var input: [String: JSONValue] = ["command": .string(command)]
    if background { input["run_in_background"] = .bool(true) }
    if let description { input["description"] = .string(description) }
    return .toolUse(id: id, name: "Bash", input: .object(input))
}

private func started(_ toolID: String, _ taskID: String) -> TranscriptRecord {
    .toolResult(toolUseID: toolID, text: "Command running in background with ID: \(taskID). Output is being written to: /private/tmp/x/tasks/\(taskID).output. You will be notified when it completes.", isError: false)
}

private func transcript(_ records: [TranscriptRecord]) -> Transcript {
    var t = Transcript()
    t.append(records)
    return t
}

@Test func aBackgroundBashRunsUntilItsNotice() {
    let t = transcript([
        bash("t1", "npm test", description: "Run tests", result: nil), started("t1", "b1"),
        bash("t2", "ls", background: false, result: nil), .toolResult(toolUseID: "t2", text: "a", isError: false),
    ])
    let tasks = BackgroundCommands.derive(t.items)
    #expect(tasks == [BackgroundCommand(id: "b1", toolUseID: "t1", label: "Run tests", command: "npm test",
                                     outputPath: "/private/tmp/x/tasks/b1.output", state: .running)])
    #expect(BackgroundCommands.runningToolIDs(t.items) == ["t1"])
}

@Test func aNoticeOrAStopEndsIt() {
    let t = transcript([
        bash("t1", "npm test", result: nil), started("t1", "b1"),
        bash("t2", "vite", result: nil), started("t2", "b2"),
        bash("t3", "sleep 99", result: nil), started("t3", "b3"),
        .notice(uuid: "n1", title: "npm test · done", detail: nil, taskID: "b1"),
        .notice(uuid: "n2", title: "vite · failed (exit 143)", detail: nil, taskID: "b2"),
        .toolUse(id: "t4", name: "TaskStop", input: .object(["task_id": .string("b3")])),
    ])
    let tasks = BackgroundCommands.derive(t.items)
    #expect(tasks.map(\.state) == [.stopped, .failed(exitCode: 143), .done])     // newest first
    #expect(tasks.map(\.label) == ["sleep 99", "vite", "npm test"])
    #expect(BackgroundCommands.runningToolIDs(t.items).isEmpty)
}

@Test func runningComeFirst() {
    let t = transcript([
        bash("t1", "a", result: nil), started("t1", "b1"),
        bash("t2", "b", result: nil), started("t2", "b2"),
        .notice(uuid: "n2", title: "b · done", detail: nil, taskID: "b2"),
    ])
    #expect(BackgroundCommands.derive(t.items).map(\.id) == ["b1", "b2"])
}

@Test func notStartedOrForegroundIsNoTask() {
    let t = transcript([
        bash("t1", "npm test", result: nil),                                          // no result yet
        bash("t2", "x", result: nil), .toolResult(toolUseID: "t2", text: "denied", isError: true),
    ])
    #expect(BackgroundCommands.derive(t.items).isEmpty)
}

@Test func aBackgroundCommandStillGoingShowsRunningNotDone() {
    let call = ToolCall(id: "t1", name: "Bash", input: .object(["command": .string("npm test")]),
                        result: ToolResult(text: "Command running in background with ID: b1.", isError: false))
    #expect(ToolState(call, agentWorking: false, inBackground: true) == .running)
    #expect(ToolState(call, agentWorking: false) == .done)
}

@Test func aCommandMovedToTheBackgroundCounts() {
    let t = transcript([
        bash("t1", "swift test", background: false, result: nil),
        .toolResult(toolUseID: "t1", text: "Command did not complete within its 120s timeout and was moved to the background (ID: b7g). Output is being written to: /private/tmp/x/tasks/b7g.output. You will be notified when it completes.", isError: false),
    ])
    #expect(BackgroundCommands.derive(t.items) == [BackgroundCommand(id: "b7g", toolUseID: "t1", label: "swift test", command: "swift test",
                                                                   outputPath: "/private/tmp/x/tasks/b7g.output", state: .running)])
}
