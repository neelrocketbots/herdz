import Foundation
import Testing
@testable import HerdzCore

private func sh(_ line: String) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", line]
    let out = Pipe()
    p.standardOutput = out
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// MARK: Relay

@Test func relayMessageNamesTheSubagentAndItsAgentID() {
    let m = SubagentRelay.message(description: "Clean the build", agentID: "a1b2c3", text: "  also remove dist  \n")
    #expect(m == #"Use SendMessage to tell your subagent "Clean the build" (agent id a1b2c3): also remove dist"#)
}

@Test func relayMessageKeepsTheQuoteClosedAndOneLine() {
    let m = SubagentRelay.message(description: "Fix \"login\"\nbug", agentID: "a9", text: "hi")
    #expect(m == #"Use SendMessage to tell your subagent "Fix 'login' bug" (agent id a9): hi"#)
    #expect(SubagentRelay.message(description: nil, agentID: "a9", text: "hi").contains(#""Subagent""#))
    #expect(SubagentRelay.message(description: "  ", agentID: "a9", text: "hi").contains(#""Subagent""#))
}

@Test func relayMessageParsesBack() {
    let text = "line one\nline two: with a colon"
    let m = SubagentRelay.message(description: "Run the tests", agentID: "afix-robustness-96dd", text: text)
    #expect(SubagentRelay.parse(m) == .init(description: "Run the tests", agentID: "afix-robustness-96dd", text: text))
    #expect(SubagentRelay.parse("Use SendMessage please") == nil)
    #expect(SubagentRelay.parse(#"Use SendMessage to tell your subagent "x" (agent id ../etc): hi"#) == nil)
    #expect(SubagentRelay.parse("hello") == nil)
}

// MARK: Usage and report

@Test func usageParsesSyncResultAndNoticeForms() {
    let sync = "Done.\nagentId: aaa9 (use SendMessage with to: 'aaa9', summary: '<recap>' to continue this agent)\n<usage>subagent_tokens: 254179\ntool_uses: 60\nduration_ms: 494210</usage>"
    #expect(SubagentUsage.parse(sync) == SubagentUsage(toolUses: 60, durationMs: 494210))
    let notice = "<usage><subagent_tokens>43621</subagent_tokens><tool_uses>11</tool_uses><duration_ms>132228</duration_ms></usage>"
    #expect(SubagentUsage.parse(notice) == SubagentUsage(toolUses: 11, durationMs: 132228))
    #expect(SubagentUsage.parse("no usage here") == nil)
    #expect(SubagentUsage.parse("<usage>total_tokens: 5</usage>") == nil)
}

@Test func reportTextDropsTheAgentIDLineAndUsage() {
    let sync = "## Summary\n**All 42 tests pass.**\n\nagentId: aaa9 (use SendMessage with to: 'aaa9')\n<usage>tool_uses: 3</usage>"
    #expect(SubagentSummary.reportText(sync) == "## Summary\n**All 42 tests pass.**")
    #expect(SubagentSummary.reportText("Plain report") == "Plain report")
}

private func agent(_ id: String, phase: SubagentPhase, created: Int64? = 1000, modified: Int64 = 1100, toolUses: Int? = nil,
                   toolUseID: String? = "toolu_1") -> SubagentState {
    SubagentState(id: id, meta: SubagentMeta(agentType: "general-purpose", description: "Run the tests", toolUseID: toolUseID,
                                             model: "haiku", finished: phase == .done),
                  modified: modified, phase: phase, transcript: nil, created: created, toolUses: toolUses)
}

@Test func runningSummaryCountsFromItsStart() {
    let s = SubagentSummary.make(agent("a1", phase: .running, toolUses: 4), items: [], now: 1130)
    #expect(s.status == .running)
    #expect(s.seconds == 130)
    #expect(s.toolUses == 4)
    #expect(s.type == "general-purpose" && s.model == "haiku")
    #expect(s.report == nil)
}

@Test func syncSummaryTakesUsageAndReportFromTheResult() {
    let result = "## Report\nAll 42 tests pass.\nagentId: a1 (use SendMessage with to: 'a1')\n<usage>subagent_tokens: 9\ntool_uses: 7\nduration_ms: 65400</usage>"
    let call = ToolCall(id: "toolu_1", name: "Agent", input: .object([:]), result: ToolResult(text: result, isError: false))
    let s = SubagentSummary.make(agent("a1", phase: .done, toolUses: 3), items: [.tool(call)], now: 5000)
    #expect(s.status == .done)
    #expect(s.seconds == 65)
    #expect(s.toolUses == 7)
    #expect(s.report == "## Report\nAll 42 tests pass.")
    #expect(s.reportFirstLine == "Report")
}

@Test func asyncSummaryTakesTheReportFromItsNoticeAndTimeFromTheFile() {
    let launch = ToolCall(id: "toolu_1", name: "Agent", input: .object([:]),
                          result: ToolResult(text: "Async agent launched successfully.\nagentId: b2 (internal ID)", isError: false))
    let items: [ChatItem] = [.tool(launch), .notice(id: "n", title: "Run the tests · done", detail: "**All pass.**\nMore", taskID: "b2")]
    let s = SubagentSummary.make(agent("b2", phase: .done, created: 1000, modified: 1090, toolUseID: nil), items: items, now: 5000)
    #expect(s.status == .done)
    #expect(s.seconds == 90)
    #expect(s.report == "**All pass.**\nMore")
    #expect(s.reportFirstLine == "All pass.")
}

@Test func aFailedNoticeMarksTheSummaryFailed() {
    let items: [ChatItem] = [.notice(id: "n", title: "Run the tests · failed", detail: "Boom", taskID: "b2")]
    let s = SubagentSummary.make(agent("b2", phase: .done, toolUseID: nil), items: items, now: 5000)
    #expect(s.status == .failed)
    #expect(s.report == "Boom")
}

@Test func shortDurations() {
    #expect(ShortDuration.text(45) == "45s")
    #expect(ShortDuration.text(125) == "2m 05s")
    #expect(ShortDuration.text(3840) == "1h 04m")
    #expect(ShortDuration.text(-3) == "0s")
    #expect(ShortDuration.spoken(1) == "1 second")
    #expect(ShortDuration.spoken(125) == "2 minutes 5 seconds")
    #expect(ShortDuration.spoken(120) == "2 minutes")
    #expect(ShortDuration.spoken(3660) == "1 hour 1 minute")
}

// MARK: Listing

@Test func listingReadsBirthAndToolCounts() throws {
    let listing = try #require(SubagentPaths.parseListing("2000\n900 1990 5 agent-a1.jsonl\n800 950 - agent-a0.jsonl\n990 agent-old.jsonl\n"))
    #expect(listing.files == [SubagentFile(id: "a1", modified: 1990, created: 900, toolUses: 5),
                              SubagentFile(id: "old", modified: 990),
                              SubagentFile(id: "a0", modified: 950, created: 800, toolUses: nil)])
}

@Test func listLineCountsToolCallsInAShell() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: "herdz-act-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let lines = [
        #"{"type":"assistant","message":{"content":[{"id":"t1","input":{},"name":"Bash","type":"tool_use"},{"name":"Read","type":"tool_use"}]}}"#,
        // A result quoting a transcript: escaped quotes don't count.
        #"{"type":"user","message":{"content":[{"type":"tool_result","content":"{\"type\":\"tool_use\"}"}]}}"#,
    ]
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: base.appending(path: "agent-a1.jsonl"))
    let listing = try #require(SubagentPaths.parseListing(try sh(SubagentPaths.listLine(directory: base.path))))
    let file = try #require(listing.files.first)
    #expect(file.id == "a1")
    #expect(file.toolUses == 2)
    #expect(file.created != nil && file.created! <= file.modified)
}

@Test func trackerKeepsTheLastToolCountOnceTheListingStopsCounting() async throws {
    struct NoFiles: TranscriptSource {
        func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
            throw HCError.rpc(code: -32000, message: "no file", kind: "not_found", hint: nil)
        }
    }
    final class Listing: CommandRunner, @unchecked Sendable {
        var text = ""
        func run(_ line: String, timeout: Int) async throws -> ExecResult { ExecResult(code: 0, stdout: Data(text.utf8)) }
    }
    let runner = Listing()
    let tracker = SubagentTracker(source: NoFiles(), runner: runner)
    let session = SessionRef(configDir: "/c", sessionID: "s", cwd: "/r", transcriptPath: "/p/s.jsonl", updatedAt: nil)
    runner.text = "2000\n1000 1990 6 agent-a1.jsonl\n"
    var snap = try await tracker.refresh(session: session, tails: .none)
    #expect(snap.agents.first?.toolUses == 6)
    #expect(snap.agents.first?.created == 1000)
    runner.text = "9000\n1000 1990 - agent-a1.jsonl\n"
    snap = try await tracker.refresh(session: session, tails: .none)
    #expect(snap.agents.first?.toolUses == 6)
}

// MARK: Background probe

@Test func backgroundProbeReadsTimesAndTheLastLine() throws {
    let paths = ["/t/tasks/a.output", "/t/tasks/b.output", "/t/tasks/c.output"]
    let text = "2000\n1000 1500 \u{1B}[32m✓ 42 passed\u{1B}[0m\n-\n1200 1300 \n"
    let parsed = try #require(BackgroundProbe.parse(text, paths: paths))
    #expect(parsed.now == 2000)
    #expect(parsed.files[paths[0]] == BackgroundFileInfo(created: 1000, modified: 1500, lastLine: "✓ 42 passed"))
    #expect(parsed.files[paths[1]] == nil)
    #expect(parsed.files[paths[2]] == BackgroundFileInfo(created: 1200, modified: 1300, lastLine: nil))
    #expect(parsed.files[paths[0]]?.seconds(running: true, now: 2000) == 1000)
    #expect(parsed.files[paths[0]]?.seconds(running: false, now: 2000) == 500)
    #expect(BackgroundProbe.parse("", paths: paths) == nil)
}

@Test func backgroundProbeRunsInAShell() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: "herdz-bg-\(UUID().uuidString)/tasks")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base.deletingLastPathComponent()) }
    let out = base.appending(path: "x y.output")
    try Data("first\nprogress 10%\rprogress 100% \\n kept\n\n   \n".utf8).write(to: out)
    let paths = [out.path, base.appending(path: "missing.output").path]
    let parsed = try #require(BackgroundProbe.parse(try sh(BackgroundProbe.line(paths: paths)), paths: paths))
    #expect(parsed.files[out.path]?.lastLine == #"progress 100% \n kept"#)
    #expect(parsed.files[paths[1]] == nil)
}
