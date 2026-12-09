import Foundation
import Synchronization
import Testing
@testable import Herdz
import HerdzCore

/// Answers the repo line and the subagent listing line; records every line.
final class StatusRunner: CommandRunner, Sendable {
    let repo = Mutex<String>("main\n\u{1E}{\"number\":108,\"state\":\"OPEN\",\"url\":\"https://github.com/o/r/pull/108\"}")
    let listing = Mutex<String>("2000\n")
    let lines = Mutex<[String]>([])
    /// Test knob: the subagent listing fails (the link dropped).
    let failListing = Mutex(false)
    /// Test knob: the repo read fails.
    let failRepo = Mutex(false)
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        lines.withLock { $0.append(line) }
        if !line.hasPrefix("git -C"), failListing.withLock({ $0 }) { throw ActionError.offline }
        if line.hasPrefix("git -C"), failRepo.withLock({ $0 }) { throw ActionError.offline }
        let out = line.hasPrefix("git -C") ? repo.withLock { $0 } : listing.withLock { $0 }
        return ExecResult(code: 0, stdout: Data(out.utf8))
    }
    var repoCalls: Int { lines.withLock { $0.filter { $0.hasPrefix("git -C") }.count } }
}

private let path = "/c/projects/-r/s1.jsonl"
private let dir = "/c/projects/-r/s1/subagents"

private func terminalJSON(state: String, turn: Int = 1, statusMs: Int64 = 2_000_000) -> String {
    #"{"address":"t1","state":"live","turn":\#(turn),"status_ms":\#(statusMs),"status":{"state":"\#(state)","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#
}

private func toolUse(_ uuid: String, _ calls: [(String, String)], sidechain: Bool = false, usage: Bool = false) -> String {
    let blocks = calls.map { #"{"type":"tool_use","id":""# + $0.0 + #"","name":""# + $0.1 + #"","input":{"command":"rm -rf .build","description":"Clean"}}"# }
    let u = usage ? #","model":"claude-opus-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":300,"cache_read_input_tokens":269698}"# : ""
    return #"{"type":"assistant","isSidechain":\#(sidechain),"uuid":""# + uuid + #"","message":{"content":["# + blocks.joined(separator: ",") + "]" + u + "}}\n"
}

private func toolResult(_ id: String, sidechain: Bool = false) -> String {
    #"{"type":"user","isSidechain":\#(sidechain),"uuid":"r-\#(id)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]}}"# + "\n"
}

private func meta(_ toolUseID: String, finished: Bool = false) -> String {
    #"{"agentType":"general-purpose","description":"Clean up","toolUseId":"\#(toolUseID)","model":"sonnet"\#(finished ? #","finished":true"# : "")}"#
}

private final class Capture: @unchecked Sendable {
    var expected: String?? = .none
    var recheck: LiveCall? = .none
}

@MainActor
private func model(_ src: MemorySource, runner: StatusRunner, state: String = "blocked", capture: Capture? = nil,
                   screen: (@Sendable (String) async throws -> String)? = nil) throws -> (ChatModel, HerdrStore) {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: terminalJSON(state: state))])
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" },
        approve: { _, _, expected, pending in
            // Like AgentActions with a live prompt that still matches the one shown.
            capture?.expected = .some(expected.toolUseID)
            capture?.recheck = .some(try await pending(expected.prompt ?? PromptStamp(statusMs: nil, msg: nil)))
        },
        runner: runner, screen: screen)
    return (ChatModel(terminalID: "t1", store: store, deps: deps), store)
}

/// Main transcript waiting on a foreground Agent call; subagent a1 has one open Bash call, written at 1999 s.
private func foregroundSubagent(_ src: MemorySource, _ runner: StatusRunner) {
    src.set(path, toolUse("m1", [("toolu_agent", "Agent")], usage: true))
    src.set(dir + "/agent-a1.jsonl", toolUse("s1", [("toolu_sub", "Bash")], sidechain: true))
    src.set(dir + "/agent-a1.meta.json", meta("toolu_agent"))
    runner.listing.withLock { $0 = "2000\n1999 agent-a1.jsonl\n" }
}

@MainActor @Test func stripShowsModelContextBranchAndPR() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, toolUse("m1", [("toolu_1", "Bash")], usage: true))
    let (m, _) = try model(src, runner: runner, state: "idle")
    await m.refresh()
    await m.refreshRepo()
    #expect(m.contextMeter?.modelName == "Opus 5.5")
    #expect(m.contextMeter?.percent == 27)
    #expect(m.repo == RepoStatus(branch: "main", pullRequest: PullRequest(number: 108, state: "OPEN", url: "https://github.com/o/r/pull/108")))
}

@MainActor @Test func contextPercentUsesTheAccountsWindow() async throws {
    // A subscription's `.claude.json` gives Opus 5.5 a 400K window: the strip says what the Mac's statusline says.
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, toolUse("m1", [("toolu_1", "Bash")], usage: true))
    src.set("/c/.claude.json", #"{"cachedGrowthBookFeatures":{"tengu_glimmering_blanket":{"windows":{"claude-opus-5-5":400000}}}}"#)
    let (m, _) = try model(src, runner: runner, state: "idle")
    await m.refresh()
    let table = try #require(m.contextMeter?.percent)
    await m.loadContextWindows()
    #expect(m.contextMeter?.windowTokens == 400_000)
    #expect((m.contextMeter?.percent ?? 0) > table)
}

@MainActor @Test func repoIsReadOncePerTurn() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, store) = try model(src, runner: runner, state: "idle")
    await m.refresh()
    await m.refreshRepo()
    await m.refreshRepo()
    #expect(runner.repoCalls == 1)
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: terminalJSON(state: "idle", turn: 2))])
    await m.refreshRepo()
    #expect(runner.repoCalls == 2)
}

@MainActor @Test func notARepoHidesBranch() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    runner.repo.withLock { $0 = "" }          // no separator: git didn't answer
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, _) = try model(src, runner: runner, state: "idle")
    await m.refresh()
    await m.refreshRepo()
    #expect(m.repo == nil)
}

@MainActor @Test func footerReadsTheScreen() async throws {
    let src = MemorySource()
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, _) = try model(src, runner: StatusRunner(), state: "idle", screen: { _ in "a\n\u{1B}[2m  ⏵⏵ auto mode on\u{1B}[0m\n\n" })
    #expect(m.canReadFooter)
    #expect(await m.readFooter() == ["a", "  ⏵⏵ auto mode on"])
    let (none, _) = try model(src, runner: StatusRunner(), state: "idle")
    #expect(!none.canReadFooter)
    #expect(await none.readFooter() == nil)
}

@MainActor @Test func subagentsAreCountedAndLinked() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let (m, _) = try model(src, runner: runner, state: "working")
    await m.refresh()
    await m.refreshSubagents()
    #expect(m.subagents.runningCount == 1)
    let call = try #require(m.transcript.openToolCalls.first)
    #expect(m.subagents.agent(for: call)?.lastLine == "Bash · rm -rf .build")
    #expect(m.subagentChatModel(for: "a1") != nil)
}

@MainActor @Test func subagentPromptOffersYesAndRechecksItsCall() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let capture = Capture()
    let (m, _) = try model(src, runner: runner, capture: capture)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    let target = try #require(m.pendingApproval)
    #expect(target.source == .subagent(id: "a1", description: "Clean up"))
    #expect(ApprovalPrompt(pending: target.call).decisions == [.yes, .no])
    #expect(await m.approve(.yes))
    #expect(capture.expected == .some("toolu_sub"))
    #expect(capture.recheck == .some(.named("toolu_sub")))
}

@MainActor @Test func subagentCallAnsweredOnTheMacFailsTheRecheck() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let capture = Capture()
    let (m, _) = try model(src, runner: runner, capture: capture)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval?.call.id == "toolu_sub")
    // Answered on the Mac before the phone's Yes: the re-check sees no pending call, so AgentActions refuses the keys.
    src.set(dir + "/agent-a1.jsonl", toolUse("s1", [("toolu_sub", "Bash")], sidechain: true) + toolResult("toolu_sub", sidechain: true))
    await m.approve(.yes)
    #expect(capture.expected == .some("toolu_sub"))
    #expect(capture.recheck == .some(.unknown))
}

@MainActor @Test func twoAskingSubagentsOfferOnlyNo() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    src.set(dir + "/agent-a2.jsonl", toolUse("s2", [("toolu_sub2", "Write")], sidechain: true))
    src.set(dir + "/agent-a2.meta.json", meta("toolu_other"))
    runner.listing.withLock { $0 = "2000\n1999 agent-a1.jsonl\n1998 agent-a2.jsonl\n" }
    let (m, _) = try model(src, runner: runner)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval == nil)
    #expect(ApprovalPrompt(pending: m.pendingApproval?.call).decisions == [.no])
}

@MainActor @Test func unreadSubagentsOfferOnlyNo() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let (m, _) = try model(src, runner: runner)
    await m.refresh()                        // subagents not listed yet
    #expect(m.pendingApproval == nil)
}

@MainActor @Test func recheckWithoutALiveTrackerTypesNoKeys() async throws {
    let src = MemorySource()
    src.set(path, toolUse("m1", [("toolu_agent", "Agent")], usage: true))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: terminalJSON(state: "blocked"))])
    let capture = Capture()
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" },
        approve: { _, _, expected, pending in
            capture.expected = .some(expected.toolUseID)
            capture.recheck = .some(try await pending(expected.prompt ?? PromptStamp(statusMs: nil, msg: nil)))
        })
    let m = ChatModel(terminalID: "t1", store: store, deps: deps)
    await m.refresh()
    #expect(await m.approve(.yes) == false)
    #expect(capture.expected != nil)    // the approval reached its re-check
    #expect(capture.recheck == .none)   // no tracker: the re-check threw, so no keys
}

@MainActor @Test func recheckThatCannotReadTheSubagentTypesNoKeys() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let capture = Capture()
    let (m, _) = try model(src, runner: runner, capture: capture)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval?.call.id == "toolu_sub")
    // The re-check must not answer from the old snapshot: the failed read throws, so no keys are typed.
    runner.failListing.withLock { $0 = true }
    #expect(await m.approve(.yes) == false)
    #expect(capture.expected == .some("toolu_sub"))
    #expect(capture.recheck == .none)
    #expect(m.approveError != nil)
}

@MainActor @Test func mainCallNeedsAListingFromAfterTheBlock() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "1999\n" }          // listed before the block began (2000 s)
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, _) = try model(src, runner: runner)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval == nil)
    runner.listing.withLock { $0 = "2000\n" }
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval == ApprovalTarget(call: try #require(m.transcript.pendingToolUse), source: .main))
}

@MainActor @Test func statusMessageNamingAnotherToolOffersOnlyNo() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let (m, store) = try model(src, runner: runner)
    let json = terminalJSON(state: "blocked").replacingOccurrences(of: #""app":"claude-code""#, with: #""app":"claude-code","msg":"approve Write: a.txt""#)
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: json)])
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.blockedPrompt?.msg == "approve Write: a.txt")
    #expect(m.pendingApproval == nil)                   // the subagent's open call is a Bash call
}

@MainActor @Test func subagentCallReplacedOnTheMacFailsTheRecheck() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    let capture = Capture()
    let (m, _) = try model(src, runner: runner, capture: capture)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval?.call.id == "toolu_sub")
    // Answered on the Mac and a new call asked: the re-check names the new call, so AgentActions refuses the keys.
    src.set(dir + "/agent-a1.jsonl", toolUse("s1", [("toolu_sub", "Bash")], sidechain: true) + toolResult("toolu_sub", sidechain: true)
            + toolUse("s2", [("toolu_sub_b", "Bash")], sidechain: true))
    await m.approve(.yes)
    #expect(capture.expected == .some("toolu_sub"))
    #expect(capture.recheck == .some(.named("toolu_sub_b")))
}

@MainActor @Test func openMainAndSubagentCallsOfferOnlyNo() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    foregroundSubagent(src, runner)
    // A main Bash call is open as well as the subagent's: either could be asking.
    src.set(path, toolUse("m1", [("toolu_agent", "Agent")]) + toolUse("m2", [("toolu_main", "Bash")]))
    let (m, _) = try model(src, runner: runner)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval == nil)
}

// MARK: - The answer is bound to the live prompt (real AgentActions)

/// `terminal.get` answers with `live`; every request is recorded.
private final class PromptChannel: HCChannel, @unchecked Sendable {
    let lines: AsyncThrowingStream<String, Error>
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    let live: Mutex<PromptStamp>
    let methods = Mutex<[String]>([])
    init(live: PromptStamp) {
        (lines, continuation) = AsyncThrowingStream.makeStream()
        self.live = Mutex(live)
    }
    func send(_ line: String) async throws {
        guard let req = try? JSONValue(parsing: line), let id = req["id"] else { return }
        let method = req["method"]?.stringValue ?? ""
        methods.withLock { $0.append(method) }
        var result: JSONValue = .object([:])
        if method == "terminal.get" {
            let stamp = live.withLock { $0 }
            var status: [String: JSONValue] = ["state": .string("blocked"), "app": .string("claude-code"), "kind": .string("permission")]
            if let msg = stamp.msg { status["msg"] = .string(msg) }
            var t: [String: JSONValue] = ["address": .string("t1"), "status": .object(status)]
            if let ms = stamp.statusMs { t["status_ms"] = .int(Int64(ms)) }
            result = .object(t)
        } else if method == "terminal.read" {
            result = .object(["text": .string(" Do you want to proceed?\n ❯ 1. Yes\n   2. No\n")])
        }
        continuation.yield(try JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result]).serialized())
    }
    func close() async { continuation.finish() }
    var typedKeys: Bool { methods.withLock { $0.contains("terminal.keys") } }
}

private func bash(_ uuid: String, _ id: String, _ command: String, sidechain: Bool = false) -> String {
    #"{"type":"assistant","isSidechain":\#(sidechain),"uuid":""# + uuid + #"","message":{"content":[{"type":"tool_use","id":""# + id
        + #"","name":"Bash","input":{"command":""# + command + #""}}]}}"# + "\n"
}

private let promptA = PromptStamp(statusMs: 2_000_000, msg: "approve Bash: touch a")
private let promptB = PromptStamp(statusMs: 2_005_000, msg: "approve Bash: rm -rf x")

/// Main call A (`touch a`) and subagent b1's call B (`rm -rf x`) are open; the store shows A's prompt.
@MainActor
private func liveModel(_ live: PromptStamp,
                       fake: (@Sendable (String, ApprovalDecision, ApprovalExpectation, @Sendable (PromptStamp) async throws -> LiveCall) async throws -> Void)? = nil)
    async throws -> (ChatModel, PromptChannel, StatusRunner) {
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, bash("m1", "toolu_a", "touch a"))
    src.set(dir + "/agent-b1.jsonl", bash("s1", "toolu_b", "rm -rf x", sidechain: true))
    src.set(dir + "/agent-b1.meta.json", meta("toolu_other"))
    runner.listing.withLock { $0 = "2000\n1999 agent-b1.jsonl\n" }
    let channel = PromptChannel(live: live)
    let client = HCClient(channel: channel)
    await client.start()
    let actions = AgentActions(client: client)
    let store = HerdrStore()
    let json = terminalJSON(state: "blocked").replacingOccurrences(of: #""app":"claude-code""#, with: #""app":"claude-code","msg":"approve Bash: touch a""#)
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: json)])
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" },
        approve: fake ?? { t, d, expected, pending in try await actions.approve(terminal: t, decision: d, expected: expected, currentPending: pending) },
        runner: runner)
    let m = ChatModel(terminalID: "t1", store: store, deps: deps)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    return (m, channel, runner)
}

@MainActor @Test func allowGoesThroughWhenTheMacStillShowsTheSamePrompt() async throws {
    let (m, channel, _) = try await liveModel(promptA)
    #expect(m.pendingApproval?.call.id == "toolu_a")
    #expect(await m.approve(.yes))
    #expect(channel.typedKeys)
}

@MainActor @Test func allowIsRefusedWhenTheStoreLagsANewPrompt() async throws {
    // A was approved on the Mac and its Bash still runs; B now asks to run `rm -rf x`, but the store still
    // carries A's message, so the sheet shows A. Allow must not type "1": it would approve B.
    let (m, channel, runner) = try await liveModel(promptB)
    #expect(m.blockedPrompt == promptA)
    #expect(m.pendingApproval?.call.id == "toolu_a")
    runner.listing.withLock { $0 = "2005\n2004 agent-b1.jsonl\n" }
    #expect(await m.approve(.yes) == false)
    #expect(!channel.typedKeys)
    #expect(m.approveError == ActionError.promptChanged.message)
}

@MainActor @Test func recheckResolvesAgainstTheLivePromptNotTheStore() async throws {
    // Same lag, through the re-check alone: given B's live prompt it names B's call, not A's.
    let capture = Capture()
    let (m, _, runner) = try await liveModel(promptB) { _, _, expected, pending in
        capture.expected = .some(expected.toolUseID)
        capture.recheck = .some(try await pending(promptB))
    }
    runner.listing.withLock { $0 = "2005\n2004 agent-b1.jsonl\n" }
    await m.approve(.yes)
    #expect(capture.expected == .some("toolu_a"))
    #expect(capture.recheck == .some(.named("toolu_b")))
}

@Test func stripSymbolsFollowContextAndPRState() {
    #expect(StatusSymbols.gaugeSymbol(0) == "gauge.with.dots.needle.0percent")
    #expect(StatusSymbols.gaugeSymbol(33) == "gauge.with.dots.needle.0percent")
    #expect(StatusSymbols.gaugeSymbol(66) == "gauge.with.dots.needle.33percent")
    #expect(StatusSymbols.gaugeSymbol(67) == "gauge.with.dots.needle.67percent")
    #expect(StatusSymbols.gaugeSymbol(34) == "gauge.with.dots.needle.33percent")
    #expect(StatusSymbols.gaugeSymbol(89) == "gauge.with.dots.needle.67percent")
    #expect(StatusSymbols.gaugeSymbol(90) == "gauge.with.dots.needle.100percent")
    #expect(StatusSymbols.prSymbol("MERGED") == "arrow.triangle.merge")
    #expect(StatusSymbols.prSymbol("CLOSED") == "xmark.circle")
    #expect(StatusSymbols.prSymbol("OPEN") == "arrow.triangle.pull")
}

@Suite struct SubagentLabelTests {
    @Test func runningCountLabel() {
        #expect(SubagentLabels.running(1) == "1 subagent running")
        #expect(SubagentLabels.running(3) == "3 subagents running")
    }
    @Test func phaseLabels() {
        #expect(SubagentLabels.phase(.running) == "Running")
        #expect(SubagentLabels.phase(.quiet) == "No recent activity")
        #expect(SubagentLabels.phase(.done) == "Done")
    }
}

@Suite struct SubagentLinkTests {
    static func state(_ id: String, toolUse: String?, phase: SubagentPhase) -> SubagentState {
        SubagentState(id: id, meta: SubagentMeta(agentType: nil, description: "d", toolUseID: toolUse, model: nil, finished: phase == .done),
                      modified: 0, phase: phase, transcript: nil)
    }
    static let snapshot = SubagentSnapshot(now: 100, agents: [
        state("a1", toolUse: "toolu_1", phase: .running),
        state("b2", toolUse: nil, phase: .done),
        state("c3", toolUse: "toolu_3", phase: .quiet),
    ])

    @Test func resolvesByToolUseID() {
        let call = ToolCall(id: "toolu_1", name: "Agent", input: .object([:]), result: nil)
        #expect(Self.snapshot.agent(for: call)?.id == "a1")
    }
    @Test func resolvesByResultAgentID() {
        let call = ToolCall(id: "toolu_x", name: "Agent", input: .object([:]),
                            result: ToolResult(text: "Async agent launched.\nagentId: b2 (internal ID)", isError: false))
        #expect(Self.snapshot.agent(for: call)?.id == "b2")
    }
    @Test func unknownCallIsNil() {
        let call = ToolCall(id: "toolu_x", name: "Agent", input: .object([:]),
                            result: ToolResult(text: "agentId: zzz", isError: false))
        #expect(Self.snapshot.agent(for: call) == nil)
        #expect(Self.snapshot.agent(for: ToolCall(id: "toolu_1", name: "Bash", input: .object([:]), result: nil)) == nil)
    }
    @Test func noticeLinksOnlyKnownIDs() {
        #expect(NoticeLink.target(taskID: "b2", in: Self.snapshot) == "b2")
        #expect(NoticeLink.target(taskID: "nope", in: Self.snapshot) == nil)
        #expect(NoticeLink.target(taskID: nil, in: Self.snapshot) == nil)
    }
    @Test func headerCountsRunningOnly() {
        #expect(Self.snapshot.runningCount == 1)
        #expect(SubagentSnapshot.empty.runningCount == 0)
    }
    @Test func cardLabelIncludesTypeModelAndState() {
        let label = SubagentLabels.card(description: "Clean", type: "general-purpose", model: "Haiku", phase: .running)
        #expect(label == "Subagent: Clean, type general-purpose, model Haiku, Running")
        #expect(SubagentLabels.card(description: "Clean", type: nil, model: nil, phase: nil) == "Subagent: Clean")
    }
}

private func mainBash(_ uuid: String, _ id: String, command: String) -> String {
    #"{"type":"assistant","isSidechain":false,"uuid":"\#(uuid)","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"\#(command)"}}]}}"# + "\n"
}

/// Main has an open Bash call (`ls`) and subagent a1 an open one (`rm -rf .build`); blocked with `msg`.
@MainActor
private func askedWhileBothOpen(msg: String?) async throws -> ChatModel {
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, mainBash("m1", "toolu_main", command: "ls"))
    src.set(dir + "/agent-a1.jsonl", toolUse("s1", [("toolu_sub", "Bash")], sidechain: true))
    src.set(dir + "/agent-a1.meta.json", meta("toolu_other"))
    runner.listing.withLock { $0 = "2000\n1999 agent-a1.jsonl\n" }
    let (m, store) = try model(src, runner: runner)
    if let msg {
        let json = terminalJSON(state: "blocked").replacingOccurrences(of: #""app":"claude-code""#, with: #""app":"claude-code","msg":"\#(msg)""#)
        store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: json)])
    }
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    return m
}

@MainActor @Test func subagentAskDoesNotMarkTheMainRowWaiting() async throws {
    let m = try await askedWhileBothOpen(msg: "approve Bash: rm -rf .build")
    #expect(m.pendingApproval?.call.id == "toolu_sub")
    #expect(m.awaitingToolID == nil)
}

@MainActor @Test func mainAskMarksTheMainRowWaiting() async throws {
    let m = try await askedWhileBothOpen(msg: "approve Bash: ls")
    #expect(m.awaitingToolID == "toolu_main")
}

@MainActor @Test func unresolvedAskWithLiveSubagentsMarksNoRow() async throws {
    let m = try await askedWhileBothOpen(msg: nil)
    #expect(m.pendingApproval == nil)
    #expect(m.awaitingToolID == nil)
}

@MainActor @Test func repoReadFailureKeepsBranchAndRetries() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, store) = try model(src, runner: runner, state: "idle")
    await m.refresh()
    await m.refreshRepo()
    let before = try #require(m.repo)
    runner.failRepo.withLock { $0 = true }
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: terminalJSON(state: "idle", turn: 2))])
    await m.refreshRepo()
    #expect(m.repo == before)
    runner.failRepo.withLock { $0 = false }
    await m.refreshRepo()                       // same turn: retried because the failed read cleared repoTurn
    #expect(runner.repoCalls == 3)
    #expect(m.repo == before)
}

@MainActor @Test func doneSubagentChatStopsPollingAfterItsFinalRead() async throws {
    let src = MemorySource()
    let subPath = dir + "/agent-a1.jsonl"
    src.set(subPath, toolUse("s1", [("toolu_sub", "Bash")], sidechain: true))
    let ref = SessionRef(configDir: "/c", sessionID: "a1", cwd: "/r", transcriptPath: subPath, updatedAt: nil)
    let done = SubagentState(id: "a1", meta: nil, modified: 1999, phase: .done, transcript: nil)
    let chat = SubagentChatModel(agentID: "a1", session: ref, source: src) { done }
    var finished = false
    let task = Task { await chat.run(); finished = true }
    try await Task.sleep(for: .milliseconds(600))
    task.cancel()
    #expect(finished)                       // returned on its own, not by cancellation after waiting 10 s
    #expect(chat.isLoaded)
    #expect(!chat.transcript.items.isEmpty) // the one final read happened
}

@Test func askedLabelHasNoTrailingSpace() {
    #expect(SubagentLabels.asked(description: nil) == "Asked by a subagent")
    #expect(SubagentLabels.asked(description: "Clean up") == "Asked by subagent Clean up")
    #expect(SubagentLabels.card(description: "Clean", type: nil, model: nil, phase: .running, lastLine: "Bash · ls") == "Subagent: Clean, Running, Bash · ls")
}

// MARK: - The preview fixture (B2)

/// `-herdzPreviewChat` shows a pending `rm -rf build`: the sheet must name it, like on a device (whose
/// `AppModel.chatDeps` always passes a runner for the subagent listing).
@MainActor @Test func previewChatNamesItsPendingCall() async throws {
    let m = ChatPreviewData.model(blocked: true)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval?.call.id == "toolu_2")
    #expect(ApprovalPrompt(pending: m.pendingApproval?.call).decisions == [.yes, .no])
}

/// The device path: a blocked main call with no subagents directory (the listing prints only the Mac's
/// clock) is named once the listing is from after the block began.
@MainActor @Test func mainCallWithNoSubagentsDirectoryIsNamed() async throws {
    let src = MemorySource()
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "2001\n" }
    src.set(path, toolUse("m1", [("toolu_1", "Bash")]))
    let (m, _) = try model(src, runner: runner)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    #expect(m.pendingApproval?.call.id == "toolu_1")
}
