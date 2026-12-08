import Testing
@testable import HerdieCore

/// One tool call: id, tool name, and its input as a JSON object literal.
private typealias Call = (id: String, name: String, input: String)

private func bash(_ id: String, _ command: String = "x") -> Call { (id, "Bash", #"{"command":"\#(command)"}"#) }

private func line(_ uuid: String, _ calls: [Call], sidechain: Bool = false) -> String {
    let blocks = calls.map { #"{"type":"tool_use","id":""# + $0.id + #"","name":""# + $0.name + #"","input":"# + $0.input + "}" }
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

/// The block began at 1000 s; `readAt` defaults to a read in a refresh at that second.
private func agent(_ id: String, open: [Call], phase: SubagentPhase = .running, readAt: Int? = 1_000,
                   read: Bool = true) -> SubagentState {
    let meta = SubagentMeta(agentType: "general-purpose", description: "Desc \(id)", toolUseID: nil, model: nil, finished: phase == .done)
    return SubagentState(id: id, meta: meta, modified: 990, phase: phase,
                         transcript: read ? transcript([line("\(id)-a", open, sidechain: true)], sidechain: true) : nil,
                         transcriptReadAtSec: read ? readAt : nil)
}

private let blocked: UInt64 = 1_000_000     // ms
private let listed = 1_000                  // s
/// Main transcript with no open call: the agent launch already returned (async subagent).
private let idleMain = transcript([line("m1", [("toolu_agent", "Agent", "{}")]), result("toolu_agent")])
private let waitingOnAgent = transcript([line("m1", [("toolu_agent", "Agent", "{}")])])

private func resolve(_ subs: [SubagentState], main: Transcript = idleMain, msg: String? = nil,
                     blockedSinceMs: UInt64? = blocked, listedAtSec: Int? = listed) -> ApprovalTarget? {
    ApprovalTarget.resolve(main: main, subagents: subs, blockedSinceMs: blockedSinceMs, listedAtSec: listedAtSec, statusMsg: msg)
}

// MARK: - Freshness

@Test func scenarioA_aCachedTranscriptWithAnOldReadTimeIsUnknown() {
    // a2 is the real asker, but its transcript is from a refresh before the block: it looks idle.
    let asker = agent("a2", open: [], readAt: 999)
    let other = agent("a1", open: [bash("s1", "touch a")])
    #expect(resolve([other, asker], msg: "approve Bash: touch a") == nil)
    #expect(resolve([agent("a1", open: [bash("s1")], readAt: 999)]) == nil)
    #expect(resolve([agent("a1", open: [bash("s1")], readAt: nil)]) == nil)
    #expect(resolve([agent("a1", open: [bash("s1")], read: false)]) == nil)
    #expect(resolve([agent("a1", open: [bash("s1")], readAt: 1_000)])?.call.id == "s1")
}

@Test func readTimeUsesTheRoundedUpBlockStart() {
    let subs = [agent("a1", open: [bash("s1")], readAt: 1_000)]
    #expect(resolve(subs, blockedSinceMs: 1_000_001, listedAtSec: 1_001) == nil)
    let later = [agent("a1", open: [bash("s1")], readAt: 1_001)]
    #expect(resolve(later, blockedSinceMs: 1_000_001, listedAtSec: 1_001)?.call.id == "s1")
}

@Test func doneSubagentsNeedNoFreshRead() {
    let done = agent("a0", open: [bash("old")], phase: .done, readAt: 10)
    let unreadDone = agent("a9", open: [], phase: .done, read: false)
    #expect(resolve([done, unreadDone, agent("a1", open: [bash("s1")])])?.call.id == "s1")
}

@Test func unknownOrZeroBlockTimeIsUnknown() {
    let subs = [agent("a1", open: [bash("s1")])]
    #expect(resolve(subs, blockedSinceMs: nil) == nil)
    #expect(resolve(subs, blockedSinceMs: 0) == nil)
    let main = transcript([line("m1", [bash("toolu_1")])])
    #expect(resolve([], main: main, blockedSinceMs: nil) == nil)
    #expect(resolve([], main: main, blockedSinceMs: 0) == nil)
}

@Test func aListingFromBeforeTheBlockIsUnknown() {
    let main = transcript([line("m1", [bash("toolu_1")])])
    #expect(resolve([], main: main, listedAtSec: 999) == nil)
    #expect(resolve([], main: main, listedAtSec: nil) == nil)
    #expect(resolve([], main: main, listedAtSec: 1_000)?.source == .main)
}

@Test func moreUnfinishedSubagentsThanTheBudgetIsUnknown() {
    let idle = (0..<SubagentTracker.metaBudget).map { agent("i\($0)", open: []) }
    let asking = agent("a1", open: [bash("s1")])
    #expect(resolve(Array(idle.dropFirst()) + [asking])?.call.id == "s1")       // 24 unfinished
    #expect(resolve(idle + [asking]) == nil)                                    // 25
    // Finished ones don't count toward the budget.
    let done = (0..<5).map { agent("d\($0)", open: [], phase: .done) }
    #expect(resolve(Array(idle.dropFirst()) + done + [asking])?.call.id == "s1")
}

// MARK: - Candidates: every open call, main and subagents

@Test func scenarioB_queuedPromptsPickByDetail() {
    // a1's Bash was approved and still runs; a2 asks. No age window decides: the detail does.
    let subs = [agent("a1", open: [bash("s1", "sleep 300")]), agent("a2", open: [bash("s2", "touch fg.txt")])]
    let t = resolve(subs, msg: "approve Bash: touch fg.txt")
    #expect(t?.call.id == "s2")
    #expect(t?.source == .subagent(id: "a2", description: "Desc a2"))
    // A detail both match, or no usable msg: unknown.
    let same = [agent("a1", open: [bash("s1", "touch fg.txt")]), agent("a2", open: [bash("s2", "touch fg.txt")])]
    #expect(resolve(same, msg: "approve Bash: touch fg.txt") == nil)
    #expect(resolve(subs, msg: "approve Bash:") == nil)
    #expect(resolve(subs, msg: "waiting for input") == nil)
    #expect(resolve(subs, msg: nil) == nil)
}

@Test func mainAndSubagentCallsPickByDetail() {
    let main = transcript([line("m1", [bash("toolu_main", "git status")])])
    let subs = [agent("a1", open: [bash("s1", "rm -rf build")])]
    let t = resolve(subs, main: main, msg: "approve Bash: git status")
    #expect(t == ApprovalTarget(call: main.openToolCalls[0], source: .main))
    #expect(resolve(subs, main: main, msg: "approve Bash: rm -rf build")?.call.id == "s1")
    #expect(resolve(subs, main: main, msg: "approve Bash: ") == nil)
    #expect(resolve(subs, main: main, msg: nil) == nil)
    #expect(resolve(subs, main: main, msg: "approve Edit: x") == nil)
}

@Test func toolNameFilters() {
    let subs = [agent("a1", open: [bash("s1", "ls")]),
                agent("a2", open: [("s2", "Write", #"{"file_path":"/r/a.txt","content":"hi"}"#)])]
    #expect(resolve(subs, msg: "approve Write: /r/a.txt")?.call.id == "s2")
    #expect(resolve(subs, msg: "approve Write:")?.call.id == "s2")         // no detail: the tool alone decides
    #expect(resolve(subs, msg: "approve Bash: ls")?.call.id == "s1")
    #expect(resolve(subs, msg: "approve Read: /r/a.txt") == nil)
}

@Test func aSingleOpenCallIsNamedWithoutAMsg() {
    #expect(resolve([agent("a1", open: [bash("s1")])], msg: "something else")?.call.id == "s1")
    #expect(resolve([agent("a1", open: [bash("s1")]), agent("a2", open: [])], msg: nil)?.call.id == "s1")
    let main = transcript([line("m1", [bash("toolu_1")])])
    #expect(resolve([], main: main, msg: nil)?.source == .main)
    #expect(resolve([agent("a1", open: [])], main: main, msg: "approve : x")?.source == .main)
}

@Test func agentAndTaskCallsAreNeverCandidates() {
    // The open Agent call in main is just the launch; the subagent's Bash is the only candidate.
    #expect(resolve([agent("a1", open: [bash("s1")])], main: waitingOnAgent)?.call.id == "s1")
    let task = transcript([line("m1", [("toolu_task", "Task", "{}")])])
    #expect(resolve([agent("a1", open: [("s", "Edit", #"{"file_path":"/f"}"#)])], main: task)?.call.id == "s")
    #expect(resolve([agent("a1", open: [("s1", "Agent", #"{"prompt":"go"}"#)])]) == nil)
    #expect(resolve([], main: waitingOnAgent) == nil)
    #expect(resolve([], main: Transcript()) == nil)
}

@Test func parallelCallsNeedTheDetail() {
    let subs = [agent("a1", open: [bash("s1", "ls"), ("s2", "Write", #"{"file_path":"/f"}"#)])]
    #expect(resolve(subs) == nil)
    #expect(resolve(subs, msg: "approve Write: /f")?.call.id == "s2")
    let main = transcript([line("m1", [("toolu_agent", "Agent", "{}"), bash("toolu_bash", "make")])])
    #expect(resolve([agent("a1", open: [bash("s1", "ls")])], main: main) == nil)
    #expect(resolve([agent("a1", open: [bash("s1", "ls")])], main: main, msg: "approve Bash: make")?.source == .main)
}

// MARK: - Detail matching

@Test func truncatedDetail() {
    let subs = [agent("a1", open: [bash("s1", "npm run build -- --watch")]), agent("a2", open: [bash("s2", "npm test")])]
    #expect(resolve(subs, msg: "approve Bash: npm run b…")?.call.id == "s1")
    #expect(resolve(subs, msg: "approve Bash: npm run b...")?.call.id == "s1")
    #expect(resolve(subs, msg: "approve Bash: npm …") == nil)                    // both start with it
    #expect(resolve(subs, msg: "approve Bash: npm run build -- --watch")?.call.id == "s1")
    #expect(resolve(subs, msg: "approve Bash: npm run build -- --watch --x") == nil)
}

@Test func whitespaceIsNormalised() {
    let subs = [agent("a1", open: [bash("s1", #"git  commit\n  -m x"#)]), agent("a2", open: [bash("s2", "ls")])]
    #expect(resolve(subs, msg: "approve Bash:   git commit -m   x  ")?.call.id == "s1")
    #expect(resolve(subs, msg: "  approve Bash: git commit -m x")?.call.id == "s1")
}

@Test func primaryInputPerTool() {
    func one(_ name: String, _ input: String, _ detail: String) -> String? {
        let subs = [agent("a1", open: [("s1", name, input)]), agent("a2", open: [bash("s2", detail)])]
        return resolve(subs, msg: "approve \(name): \(detail)")?.call.id
    }
    #expect(one("Read", #"{"file_path":"/a","limit":5}"#, "/a") == "s1")
    #expect(one("Edit", #"{"old_string":"/a","file_path":"/b"}"#, "/a") == nil)    // file_path, not old_string
    #expect(one("WebFetch", #"{"prompt":"p","url":"https://x.dev"}"#, "https://x.dev") == "s1")
    #expect(one("Grep", #"{"path":"/r","pattern":"foo"}"#, "foo") == "s1")
    #expect(one("Glob", #"{"pattern":"**/*.swift"}"#, "**/*.swift") == "s1")
    #expect(one("WebSearch", #"{"query":"swift testing"}"#, "swift testing") == "s1")
    // Bash matches its command, not its description: only a2's command is "touch a".
    #expect(one("Bash", #"{"description":"touch a","command":"rm b"}"#, "touch a") == "s2")
}

@Test func unknownToolMatchesAnyStringInput() {
    let mcp = "mcp__srv__run"
    let subs = [agent("a1", open: [(mcp + "x", mcp, #"{"count":3,"beta":"two","alpha":"one"}"#)]),
                agent("a2", open: [(mcp + "y", mcp, #"{"alpha":"zero"}"#)])]
    // Which input the message shows is unknown: any string input may match, not just the first by key.
    #expect(resolve(subs, msg: "approve \(mcp): one")?.call.id == mcp + "x")
    #expect(resolve(subs, msg: "approve \(mcp): two")?.call.id == mcp + "x")
    #expect(resolve(subs, msg: "approve \(mcp): tw…")?.call.id == mcp + "x")
    #expect(resolve(subs, msg: "approve \(mcp): zero")?.call.id == mcp + "y")
    #expect(resolve(subs, msg: "approve \(mcp): three") == nil)
    // No string input: the detail can't rule it out.
    let noStrings = [agent("a1", open: [("n1", mcp, #"{"count":3}"#)])]
    #expect(resolve(noStrings, msg: "approve \(mcp): anything")?.call.id == "n1")
    // A known tool without its primary input can't match a detail.
    #expect(resolve([agent("a1", open: [("b1", "Bash", "{}")])], msg: "approve Bash: ls") == nil)
}

@Test func aSubagentLaunchingASubagentIsUnknown() {
    // a1 waits on its own Agent call (nested subagent, not followed here); a2's Bash would otherwise be the only candidate.
    let nested = agent("a1", open: [("n1", "Agent", #"{"prompt":"go"}"#)])
    #expect(resolve([nested, agent("a2", open: [bash("s2")])]) == nil)
    #expect(resolve([nested, agent("a2", open: [bash("s2", "ls")])], msg: "approve Bash: ls") == nil)
    let task = agent("a1", open: [("t1", "Task", "{}"), bash("s1", "ls")])
    #expect(resolve([task], msg: "approve Bash: ls") == nil)
    // A finished subagent's leftover launch doesn't count.
    #expect(resolve([agent("a1", open: [("n1", "Agent", "{}")], phase: .done), agent("a2", open: [bash("s2")])])?.call.id == "s2")
}

/// Claude Code shows Edit as "Update" and WebFetch as "Fetch" in its prompt (plan 4 spike, claude 2.1.337).
@Test func promptDisplayNamesMatchTheirTools() {
    let subs = [agent("a1", open: [("s1", "Edit", #"{"file_path":"/r/note.txt","old_string":"a","new_string":"b"}"#)]),
                agent("a2", open: [("s2", "WebFetch", #"{"url":"https://example.com","prompt":"p"}"#)])]
    #expect(resolve(subs, msg: "approve Update: /r/note.txt")?.call.id == "s1")
    #expect(resolve(subs, msg: "approve Fetch: https://example.com")?.call.id == "s2")
    #expect(resolve(subs, msg: "approve Update: https://example.com") == nil)
    #expect(resolve(subs, msg: "approve Fetch: /r/note.txt") == nil)
}

@Test func aBuiltInSubagentsFetchResolvesWhileItsLaunchIsOpen() {
    // The web-fetch agent: the main transcript shows only the open Agent call; the WebFetch is in the subagent's.
    let fetcher = agent("a1", open: [("s1", "WebFetch", #"{"url":"https://example.com","prompt":"title?"}"#)])
    let target = resolve([fetcher], main: waitingOnAgent, msg: "approve Fetch: https://example.com")
    #expect(target?.call.id == "s1")
    #expect(target?.source == .subagent(id: "a1", description: "Desc a1"))
}

#if DEBUG
@Test func resolveTraceIsOkExactlyWhenResolveNamesACall() {
    let cases: [(subs: [SubagentState], main: Transcript, msg: String?, blocked: UInt64?, listed: Int?, reason: String)] = [
        ([agent("a1", open: [bash("s1")], readAt: 1_000)], idleMain, nil, blocked, listed, "ok"),
        ([], idleMain, nil, nil, listed, "noStamp"),
        ([], idleMain, nil, blocked, nil, "noListedAt"),
        ([], idleMain, nil, blocked, 999, "listedBeforeBlock(999,1000)"),
        ([agent("a1", open: [bash("s1")], readAt: 999)], idleMain, nil, blocked, listed, "staleSubagent(a1)"),
        ([], idleMain, nil, blocked, listed, "candidates(0)"),
        ([agent("a1", open: [bash("s1"), bash("s2")], readAt: 1_000)], idleMain, nil, blocked, listed, "candidates(2)"),
        ([agent("a1", open: [bash("s1")], readAt: 1_000)], idleMain, "approve Bash: nope", blocked, listed, "candidates(0)"),
    ]
    for c in cases {
        let target = ApprovalTarget.resolve(main: c.main, subagents: c.subs, blockedSinceMs: c.blocked, listedAtSec: c.listed, statusMsg: c.msg)
        let trace = ApprovalTarget.resolveTrace(main: c.main, subagents: c.subs, blockedSinceMs: c.blocked, listedAtSec: c.listed, statusMsg: c.msg)
        #expect(trace == c.reason)
        #expect((trace == "ok") == (target != nil))
    }
}
#endif

// MARK: - Question and plan prompts narrow by shape

private func openMain(_ name: String, _ id: String = "q1") -> Transcript {
    transcript([line("mq", [(id, name, "{}")])])
}

@Test func aQuestionMsgNamesTheMainAskUserQuestionBesideABusySubagent() {
    let subs = [agent("a1", open: [bash("s1", "sleep 9")])]
    let target = resolve(subs, main: openMain("AskUserQuestion"), msg: "answer: Which shape? (Circle · Square)")
    #expect(target?.call.id == "q1")
    #expect(target?.source == .main)
}

@Test func anApprovePlanMsgNamesTheMainExitPlanModeBesideABusySubagent() {
    let subs = [agent("a1", open: [bash("s1", "sleep 9")])]
    #expect(resolve(subs, main: openMain("ExitPlanMode", "p1"), msg: "approve plan")?.call.id == "p1")
    #expect(resolve(subs, main: openMain("ExitPlanMode", "p1"), msg: " approve plan ")?.call.id == "p1")
}

@Test func twoOpenAskUserQuestionCallsAreUnknown() {
    let subs = [agent("a1", open: [("q2", "AskUserQuestion", "{}")])]
    #expect(resolve(subs, main: openMain("AskUserQuestion"), msg: "answer: Which shape? (A · B)") == nil)
}

@Test func aQuestionMsgWithNoAskUserQuestionCallIsUnknown() {
    #expect(resolve([agent("a1", open: [bash("s1")])], msg: "answer: Which shape? (A · B)") == nil)
}

@Test func aStaleSubagentStillBlocksAQuestionMsg() {
    let subs = [agent("a1", open: [bash("s1")], readAt: 999)]
    #expect(resolve(subs, main: openMain("AskUserQuestion"), msg: "answer: Which shape? (A · B)") == nil)
    #expect(resolve(subs, main: openMain("ExitPlanMode", "p1"), msg: "approve plan") == nil)
}

@Test func anEmptyAnswerMsgNarrowsNothing() {
    let subs = [agent("a1", open: [bash("s1")])]
    #expect(resolve(subs, main: openMain("AskUserQuestion"), msg: "answer:   ") == nil)
}

@Test func resolveTraceMatchesTheShapeNarrowing() {
    let subs = [agent("a1", open: [bash("s1")])]
    #expect(ApprovalTarget.resolveTrace(main: openMain("AskUserQuestion"), subagents: subs, blockedSinceMs: blocked,
                                        listedAtSec: listed, statusMsg: "answer: Which? (A · B)") == "ok")
}
