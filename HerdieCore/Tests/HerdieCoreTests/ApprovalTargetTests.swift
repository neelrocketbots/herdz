import Testing
@testable import HerdieCore

private func line(_ uuid: String, _ calls: [(String, String)], sidechain: Bool = false) -> String {
    let blocks = calls.map { #"{"type":"tool_use","id":""# + $0.0 + #"","name":""# + $0.1 + #"","input":{"command":"x"}}"# }
    return #"{"type":"assistant","isSidechain":\#(sidechain),"uuid":""# + uuid + #"","message":{"content":["# + blocks.joined(separator: ",") + "]}}"
}

private func result(_ id: String) -> String {
    #"{"type":"user","uuid":"r-\#(id)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]}}"#
}

private func transcript(_ lines: [String], sidechain: Bool = false) -> Transcript {
    var t = Transcript()
    t.append(lines.flatMap { TranscriptParser.parse(line: $0, includeSidechain: sidechain) })
    return t
}

private func agent(_ id: String, open: [(String, String)], phase: SubagentPhase = .running, modified: Int64 = 1_000,
                   read: Bool = true) -> SubagentState {
    let meta = SubagentMeta(agentType: "general-purpose", description: "Desc \(id)", toolUseID: nil, model: nil, finished: phase == .done)
    return SubagentState(id: id, meta: meta, modified: modified, phase: phase,
                         transcript: read ? transcript([line("\(id)-a", open, sidechain: true)], sidechain: true) : nil)
}

private let waitingOnAgent = transcript([line("m1", [("toolu_agent", "Agent")])])
private let blocked: UInt64 = 1_000_000     // ms: the subagent above wrote at 1000 s
private let listed = 1_000                  // s: the listing is not older than the block
/// Main transcript with no open call: the agent launch already returned (async subagent).
private let idleMain = transcript([line("m1", [("toolu_agent", "Agent")]), result("toolu_agent")])

@Test func mainCallWinsWhenNoBackgroundPromptsAreExpected() {
    let main = transcript([line("m1", [("toolu_1", "Bash")])])
    let t = ApprovalTarget.resolve(main: main, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: nil, listedAtSec: nil, statusMsg: nil, backgroundPrompts: false)
    #expect(t == ApprovalTarget(call: main.pendingToolUse!, source: .main))
}

@Test func mainCallIsNotGuessedWhileASubagentHasAnOpenCall() {
    let main = transcript([line("m1", [("toolu_1", "Bash")])])
    #expect(ApprovalTarget.resolve(main: main, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
}

@Test func mainCallNeedsEveryLiveSubagentReadAndAKnownBlock() {
    let main = transcript([line("m1", [("toolu_1", "Bash")])])
    let unread = [agent("a1", open: [], read: false)]
    #expect(ApprovalTarget.resolve(main: main, subagents: unread, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: main, subagents: [], blockedSinceMs: nil, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: main, subagents: [], blockedSinceMs: blocked, listedAtSec: nil, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: main, subagents: [], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true)?.source == .main)
}

@Test func mainCallPassesWhenSubagentsAreFinishedStaleOrIdle() {
    let main = transcript([line("m1", [("toolu_1", "Bash")])])
    let done = agent("a0", open: [("old1", "Bash")], phase: .done)
    let stale = agent("a9", open: [("old2", "Bash")], phase: .quiet, modified: 1_000 - ApprovalTarget.freshness - 1)
    let idle = agent("a2", open: [])
    let t = ApprovalTarget.resolve(main: main, subagents: [done, stale, idle], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true)
    #expect(t == ApprovalTarget(call: main.pendingToolUse!, source: .main))
}

@Test func aListingFromBeforeTheBlockIsUnknown() {
    let subs = [agent("a1", open: [("s1", "Bash")])]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: 999, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: nil, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: 1_000, statusMsg: nil, backgroundPrompts: true)?.call.id == "s1")
}

@Test func blockStartRoundsUpAndZeroIsUnknown() {
    let subs = [agent("a1", open: [("s1", "Bash")], modified: 1_000)]
    // 1_000_001 ms rounds up to 1001 s: a listing at 1000 s predates it.
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: 1_000_001, listedAtSec: 1_000, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: 1_000_001, listedAtSec: 1_001, statusMsg: nil, backgroundPrompts: true)?.call.id == "s1")
    // Window edge uses the rounded start: 1001 - 120 = 881.
    let edge = [agent("a1", open: [("s1", "Bash")], phase: .quiet, modified: 881)]
    let past = [agent("a1", open: [("s1", "Bash")], phase: .quiet, modified: 880)]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: edge, blockedSinceMs: 1_000_001, listedAtSec: 1_001, statusMsg: nil, backgroundPrompts: true)?.call.id == "s1")
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: past, blockedSinceMs: 1_000_001, listedAtSec: 1_001, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: 0, listedAtSec: 1_000, statusMsg: nil, backgroundPrompts: true) == nil)
}

@Test func statusMessageMustNameTheResolvedTool() {
    let subs = [agent("a1", open: [("s1", "Bash")])]
    func resolve(_ msg: String?) -> ApprovalTarget? {
        ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: msg, backgroundPrompts: true)
    }
    #expect(resolve("approve Bash: ls -la")?.call.id == "s1")
    #expect(resolve("approve Edit: a.swift") == nil)
    #expect(resolve(nil)?.call.id == "s1")
    #expect(resolve("waiting for input")?.call.id == "s1")
    #expect(resolve("approve : x")?.call.id == "s1")
    let main = transcript([line("m1", [("toolu_1", "Bash")])])
    #expect(ApprovalTarget.resolve(main: main, subagents: [], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: "approve Write: f", backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: main, subagents: [], blockedSinceMs: nil, listedAtSec: nil, statusMsg: "approve Write: f", backgroundPrompts: false) == nil)
}

@Test func singleSubagentCallUnderAnOpenAgentCall() throws {
    let t = try #require(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [agent("a1", open: [("toolu_sub", "Bash")])],
                                                blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false))
    #expect(t.call.id == "toolu_sub")
    #expect(t.call.name == "Bash")
    #expect(t.source == .subagent(id: "a1", description: "Desc a1"))
}

@Test func openTaskCallWorksLikeAgent() {
    let main = transcript([line("m1", [("toolu_task", "Task")])])
    #expect(ApprovalTarget.resolve(main: main, subagents: [agent("a1", open: [("s", "Edit")])], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false)?.call.id == "s")
}

@Test func twoSubagentsWithOpenCallsIsUnknown() {
    let subs = [agent("a1", open: [("s1", "Bash")]), agent("a2", open: [("s2", "Bash")])]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func oneSubagentWithParallelCallsIsUnknown() {
    let subs = [agent("a1", open: [("s1", "Bash"), ("s2", "Write")])]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func subagentLaunchingASubagentIsUnknown() {
    let subs = [agent("a1", open: [("s1", "Agent")])]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func otherSubagentsWithoutOpenCallsDontCount() {
    let subs = [agent("a1", open: [("s1", "Bash")]), agent("a2", open: [])]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false)?.call.id == "s1")
}

@Test func anUnreadLiveSubagentMakesItUnknown() {
    let subs = [agent("a1", open: [("s1", "Bash")]), agent("a2", open: [], read: false)]
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func finishedAndStaleSubagentsAreIgnored() {
    let done = agent("a0", open: [("old1", "Bash")], phase: .done)
    let stale = agent("a9", open: [("old2", "Bash")], phase: .quiet, modified: 1_000 - ApprovalTarget.freshness - 1)
    let asking = agent("a1", open: [("s1", "Bash")])
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [done, stale, asking], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false)?.call.id == "s1")
    // Only leftovers: unknown.
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [done, stale], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func quietButFreshSubagentCounts() {
    // Waiting on the prompt for 15 minutes makes it quiet, but it wrote just before the block began.
    let waiting = agent("a1", open: [("s1", "Bash")], phase: .quiet, modified: 999)
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [waiting], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false)?.call.id == "s1")
}

@Test func unknownBlockTimeIsUnknown() {
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: nil, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
}

@Test func mainWithAnOpenNonAgentCallBesideTheAgentIsUnknown() {
    let main = transcript([line("m1", [("toolu_agent", "Agent"), ("toolu_bash", "Bash")])])
    #expect(ApprovalTarget.resolve(main: main, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
}

@Test func backgroundSubagentOnlyWhenTheSpikeSaysSo() {
    let subs = [agent("a1", open: [("s1", "Bash")])]
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: false) == nil)
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true)?.call.id == "s1")
}

@Test func noSubagentsIsUnknown() {
    #expect(ApprovalTarget.resolve(main: waitingOnAgent, subagents: [], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
    #expect(ApprovalTarget.resolve(main: Transcript(), subagents: [], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: true) == nil)
}

// MARK: - The spike's ruling: background subagent prompts block the terminal with no open main call

@Test func spikeSaysBackgroundPromptsBlockTheTerminal() {
    #expect(SubagentApproval.backgroundPromptsBlockTerminal == true)
}

@Test func noOpenMainCallResolvesToTheSingleSubagentCall() throws {
    let t = try #require(ApprovalTarget.resolve(main: idleMain, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil,
                                                backgroundPrompts: SubagentApproval.backgroundPromptsBlockTerminal))
    #expect(t.call.id == "s1")
    #expect(t.source == .subagent(id: "a1", description: "Desc a1"))
    // A main transcript with no calls at all behaves the same.
    #expect(ApprovalTarget.resolve(main: Transcript(), subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil,
                                   backgroundPrompts: SubagentApproval.backgroundPromptsBlockTerminal)?.call.id == "s1")
}

@Test func noOpenMainCallStillNeedsTheFreshnessWindow() {
    let bg = SubagentApproval.backgroundPromptsBlockTerminal
    let stale = agent("a1", open: [("s1", "Bash")], phase: .quiet, modified: 1_000 - ApprovalTarget.freshness - 1)
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: [stale], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
    let edge = agent("a1", open: [("s1", "Bash")], phase: .quiet, modified: 1_000 - ApprovalTarget.freshness)
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: [edge], blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg)?.call.id == "s1")
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: [agent("a1", open: [("s1", "Bash")])], blockedSinceMs: nil, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
}

@Test func noOpenMainCallStillNeedsASingleCandidate() {
    let bg = SubagentApproval.backgroundPromptsBlockTerminal
    let two = [agent("a1", open: [("s1", "Bash")]), agent("a2", open: [("s2", "Bash")])]
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: two, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
    let parallel = [agent("a1", open: [("s1", "Bash"), ("s2", "Write")])]
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: parallel, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
    let launcher = [agent("a1", open: [("s1", "Agent")])]
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: launcher, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
}

@Test func noOpenMainCallStillNeedsEveryCandidateRead() {
    let bg = SubagentApproval.backgroundPromptsBlockTerminal
    let subs = [agent("a1", open: [("s1", "Bash")]), agent("a2", open: [], read: false)]
    #expect(ApprovalTarget.resolve(main: idleMain, subagents: subs, blockedSinceMs: blocked, listedAtSec: listed, statusMsg: nil, backgroundPrompts: bg) == nil)
}
