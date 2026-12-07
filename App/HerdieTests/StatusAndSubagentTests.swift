import Foundation
import Synchronization
import Testing
@testable import Herdie
import HerdieCore

/// Answers the repo line and the subagent listing line; records every line.
final class StatusRunner: CommandRunner, Sendable {
    let repo = Mutex<String>("main\n\u{1E}{\"number\":108,\"state\":\"OPEN\",\"url\":\"https://github.com/o/r/pull/108\"}")
    let listing = Mutex<String>("2000\n")
    let lines = Mutex<[String]>([])
    /// Test knob: the subagent listing fails (the link dropped).
    let failListing = Mutex(false)
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        lines.withLock { $0.append(line) }
        if !line.hasPrefix("git -C"), failListing.withLock({ $0 }) { throw ActionError.offline }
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
    var recheck: String?? = .none
}

@MainActor
private func model(_ src: MemorySource, runner: StatusRunner, state: String = "blocked", capture: Capture? = nil,
                   screen: (@Sendable (String) async throws -> String)? = nil) throws -> (ChatModel, HerdrStore) {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: terminalJSON(state: state))])
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in }, stop: { _ in "" },
        approve: { _, _, expected, pending in
            capture?.expected = .some(expected)
            capture?.recheck = .some(try await pending())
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
    #expect(capture.recheck == .some("toolu_sub"))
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
    #expect(capture.recheck == .some(nil))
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
    #expect(capture.recheck == .some("toolu_sub_b"))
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
