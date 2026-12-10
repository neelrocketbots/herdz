import Foundation
import Synchronization
import Testing
@testable import HerdzCore

/// Answers the listing line with `listing`; counts calls.
final class ListingRunner: CommandRunner, Sendable {
    let listing = Mutex<String>("")
    let code = Mutex<Int32>(0)
    let calls = Mutex<[String]>([])
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        calls.withLock { $0.append(line) }
        return ExecResult(code: code.withLock { $0 }, stdout: Data(listing.withLock { $0 }.utf8))
    }
}

private let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: "/c/projects/-r/s1.jsonl", updatedAt: nil)
private let dir = "/c/projects/-r/s1/subagents"

@Test func realMetaShapes() throws {
    let running = try #require(SubagentMeta.parse(try Fixture.text("subagent-agent.meta.json")))
    #expect(running == SubagentMeta(agentType: "general-purpose", description: "Run the tests", toolUseID: "toolu_main_1", model: "sonnet", finished: false))
    let done = SubagentMeta.parse(#"{"agentType":"codex:codex-rescue","description":"d","toolUseId":"t","model":"claude-sonnet-5-5","finished":true}"#)
    #expect(done?.finished == true)
    #expect(SubagentMeta.parse("[]") == nil)
    #expect(SubagentMeta.parse("{\"agentType\":") == nil)
}

@Test func pathsAndListing() throws {
    #expect(SubagentPaths.directory(transcriptPath: "/c/projects/-r/s1.jsonl") == dir)
    #expect(SubagentPaths.transcript(directory: dir, id: "a1") == dir + "/agent-a1.jsonl")
    #expect(SubagentPaths.meta(directory: dir, id: "a1") == dir + "/agent-a1.meta.json")
    #expect(SubagentPaths.listLine(directory: "/x/it's").hasPrefix(#"cd '/x/it'\''s' 2>/dev/null"#))
    let listing = try #require(SubagentPaths.parseListing("1000\n900 agent-old.jsonl\n990 agent-a1.jsonl\nnoise\n5 agent-../x.jsonl\n995 agent-afix-robustness-96dd.jsonl\n"))
    #expect(listing.now == 1000)
    #expect(listing.files.map(\.id) == ["afix-robustness-96dd", "a1", "old"])
    #expect(SubagentPaths.parseListing("") == nil)
    #expect(SubagentPaths.parseListing("1000\n")?.files == [])
}

/// The listing line itself, in a shell, against a scratch folder.
@Test func listLineRunsInAShell() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: "herdz-sub-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try Data("{}\n".utf8).write(to: base.appending(path: "agent-a1.jsonl"))
    try Data("{}".utf8).write(to: base.appending(path: "agent-a1.meta.json"))
    func sh(_ line: String) throws -> String {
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
    #expect(SubagentPaths.parseListing(try sh(SubagentPaths.listLine(directory: base.path)))?.files.map(\.id) == ["a1"])
    #expect(SubagentPaths.parseListing(try sh(SubagentPaths.listLine(directory: base.path + "/missing")))?.files == [])
}

@Test func agentIDFromAnAsyncLaunchResult() {
    #expect(SubagentPaths.agentID(inResult: "Async agent launched successfully.\nagentId: a0488432e75874073 (internal ID)") == "a0488432e75874073")
    // A named subagent (`name` set, Claude Code 2.1.340) is a teammate: its result says `agent_id:`.
    #expect(SubagentPaths.agentID(inResult: "Spawned successfully. (This tool result is internal metadata.)\nagent_id: aslow-counter-56d37c394a43e5b9\nname: slow-counter\nThe agent is now running and will receive instructions via mailbox.") == "aslow-counter-56d37c394a43e5b9")
    #expect(SubagentPaths.agentID(inResult: "no id here") == nil)
    #expect(SubagentPaths.agentID(inResult: "agentId: ") == nil)
}

@Test func phases() {
    let running = SubagentMeta(agentType: nil, description: nil, toolUseID: nil, model: nil, finished: false)
    var done = running; done.finished = true
    #expect(SubagentPhase.of(meta: done, modified: 1000, now: 1000) == .done)
    #expect(SubagentPhase.of(meta: running, modified: 1000, now: 1600) == .running)
    #expect(SubagentPhase.of(meta: running, modified: 1000, now: 1601) == .quiet)
    #expect(SubagentPhase.of(meta: nil, modified: 1000, now: 1001) == .running)     // meta not written yet
}

@Test func trackerReadsMetasAndRunningTails() async throws {
    let src = MemorySource()
    src.set(dir + "/agent-a1.jsonl", try Fixture.text("subagent-agent.jsonl"))
    src.set(dir + "/agent-a1.meta.json", try Fixture.text("subagent-agent.meta.json"))
    src.set(dir + "/agent-a0.jsonl", #"{"isSidechain":true,"type":"user","uuid":"x","message":{"content":"old"}}"# + "\n")
    src.set(dir + "/agent-a0.meta.json", #"{"description":"Old one","toolUseId":"toolu_old","finished":true}"#)
    let runner = ListingRunner()
    runner.listing.withLock { $0 = "2000\n1990 agent-a1.jsonl\n100 agent-a0.jsonl\n" }
    let tracker = SubagentTracker(source: src, runner: runner)
    let snap = try await tracker.refresh(session: session)
    #expect(snap.agents.map(\.id) == ["a1", "a0"])
    #expect(snap.runningCount == 1)
    let a1 = try #require(snap.agent(id: "a1"))
    #expect(a1.phase == .running)
    #expect(a1.meta?.description == "Run the tests")
    #expect(a1.lastLine == "Bash · rm -rf .build")
    #expect(a1.transcript?.openToolCalls.map(\.id) == ["toolu_sub_2"])
    #expect(snap.agent(id: "a0")?.phase == .done)
    #expect(snap.agent(id: "a0")?.transcript == nil)          // finished: never read

    // Second refresh: the finished meta is not read again; the running one is.
    let before = src.reads.withLock { $0.filter { $0.path.hasSuffix(".meta.json") }.count }
    _ = try await tracker.refresh(session: session)
    let metaReads = src.reads.withLock { $0.filter { $0.path.hasSuffix(".meta.json") }.map(\.path) }
    #expect(metaReads.count == before + 1)
    #expect(metaReads.last == dir + "/agent-a1.meta.json")
}


@Test func cardLinksByMetaOrByResultLine() async throws {
    var main = Transcript()
    main.append(try Fixture.text("subagent-main.jsonl").split(separator: "\n").flatMap { TranscriptParser.parse(line: String($0)) })
    let call = try #require(main.items.compactMap { if case .tool(let c) = $0 { c } else { nil } }.first)
    // The meta's agent has another id than the result line's `agentId: a1`, so only the meta can pick it.
    let byMeta = SubagentSnapshot(now: 0, agents: [SubagentState(id: "m1", meta: SubagentMeta(agentType: nil, description: nil, toolUseID: "toolu_main_1", model: nil, finished: false), modified: 0, phase: .running, transcript: nil)])
    #expect(byMeta.agent(for: call)?.id == "m1")
    let byResult = SubagentSnapshot(now: 0, agents: [SubagentState(id: "a1", meta: nil, modified: 0, phase: .running, transcript: nil)])
    #expect(byResult.agent(for: call)?.id == "a1")
    #expect(SubagentSnapshot.empty.agent(for: call) == nil)
}

@Test func taskNotificationCarriesItsTaskID() throws {
    let records = try Fixture.text("subagent-main.jsonl").split(separator: "\n").flatMap { TranscriptParser.parse(line: String($0)) }
    #expect(records.last == .notice(uuid: "m-u3#h0", title: "Run the tests · done",
                                    detail: "All 12 tests pass.", taskID: "a1"))
}

@Test func trackerFailsSoftAndStartsOverForANewSession() async throws {
    let src = MemorySource()
    let runner = ListingRunner()
    runner.code.withLock { $0 = 1 }
    let tracker = SubagentTracker(source: src, runner: runner)
    #expect(try await tracker.refresh(session: session) == .empty)
    runner.code.withLock { $0 = 0 }
    runner.listing.withLock { $0 = "50\n40 agent-b1.jsonl\n" }      // meta not written yet: not_found is fine
    src.set(dir + "/agent-b1.jsonl", "")
    let snap = try await tracker.refresh(session: session)
    #expect(snap.agents.map(\.id) == ["b1"])
    #expect(snap.agents.first?.meta == nil)
    let other = SessionRef(configDir: "/c", sessionID: "s2", cwd: "/r", transcriptPath: "/c/projects/-r/s2.jsonl", updatedAt: nil)
    _ = try await tracker.refresh(session: other)
    #expect(runner.calls.withLock { $0 }.last?.contains("/c/projects/-r/s2/subagents") == true)
}

@Test func quietSubagentsAreReadOnlyWhenAsked() async throws {
    let src = MemorySource()
    src.set(dir + "/agent-q1.jsonl", try Fixture.text("subagent-agent.jsonl"))
    src.set(dir + "/agent-q1.meta.json", try Fixture.text("subagent-agent.meta.json"))
    let runner = ListingRunner()
    runner.listing.withLock { $0 = "5000\n1000 agent-q1.jsonl\n" }        // silent for over 10 minutes
    let tracker = SubagentTracker(source: src, runner: runner)
    let cheap = try await tracker.refresh(session: session, tails: .running)
    #expect(cheap.agent(id: "q1")?.phase == .quiet)
    #expect(cheap.agent(id: "q1")?.transcript == nil)
    let full = try await tracker.refresh(session: session, tails: .unfinished)
    #expect(full.agent(id: "q1")?.transcript?.openToolCalls.map(\.id) == ["toolu_sub_2"])
}


@Test func noticesSavedBeforeTaskIDsStillLoad() throws {
    // A cached snapshot written before `taskID` existed.
    let old = #"{"notice":{"id":"n1","title":"Background task finished: x","detail":null}}"#
    let item = try JSONDecoder().decode(ChatItem.self, from: Data(old.utf8))
    #expect(item == .notice(id: "n1", title: "Background task finished: x", detail: nil, taskID: nil))
}

@Test func trackerBoundsMetaAndTranscriptReads() async throws {
    let src = MemorySource()
    let runner = ListingRunner()
    var listing = "10000\n"
    for i in 0..<30 {
        let id = String(format: "f%02d", i)
        let running = i < 8
        listing += "\(running ? 9990 - i : 5000 - i) agent-\(id).jsonl\n"
        src.set(dir + "/agent-\(id).jsonl", "")
        src.set(dir + "/agent-\(id).meta.json", #"{"description":"d","finished":\#(!running)}"#)
    }
    runner.listing.withLock { $0 = listing }
    let tracker = SubagentTracker(source: src, runner: runner)
    func counts() -> (metas: [String], tails: Set<String>) {
        let paths = src.reads.withLock { $0.map(\.path) }
        src.reads.withLock { $0.removeAll() }
        return (paths.filter { $0.hasSuffix(".meta.json") }, Set(paths.filter { $0.hasSuffix(".jsonl") }))
    }
    let snap = try await tracker.refresh(session: session, linkedIDs: ["f27"])
    #expect(snap.runningCount == 8)
    var c = counts()
    #expect(c.metas.count == 25)
    #expect(c.metas.contains(dir + "/agent-f27.meta.json"))
    #expect(c.tails.count == 6)

    // f00 and f01 finish: their last read comes first and counts within the cap.
    for id in ["f00", "f01"] { src.set(dir + "/agent-\(id).meta.json", #"{"description":"d","finished":true}"#) }
    _ = try await tracker.refresh(session: session, linkedIDs: ["f27"])
    c = counts()
    #expect(c.tails.count <= 6)
    #expect(c.tails.isSuperset(of: [dir + "/agent-f00.jsonl", dir + "/agent-f01.jsonl"]))
}

@Test func onlyAgentCardsLinkToSubagents() {
    let bash = ToolCall(id: "t1", name: "Bash", input: .object([:]), result: ToolResult(text: "agentId: x", isError: false))
    let snap = SubagentSnapshot(now: 0, agents: [SubagentState(id: "x", meta: SubagentMeta(agentType: nil, description: nil, toolUseID: "t1", model: nil, finished: false), modified: 0, phase: .running, transcript: nil)])
    #expect(snap.agent(for: bash) == nil)
}

@Test func sameAgentsIgnoresListingAndReadTimes() {
    let a = SubagentState(id: "x", meta: nil, modified: 10, phase: .running, transcript: nil, transcriptReadAtSec: 100)
    var later = a
    later.transcriptReadAtSec = 105
    // A later listing of the same agents: unequal as snapshots, the same for the cards.
    let first = SubagentSnapshot(now: 100, agents: [a])
    let second = SubagentSnapshot(now: 105, agents: [later])
    #expect(first != second)
    #expect(first.sameAgents(as: second))
    // Anything the cards show still counts.
    var wrote = later
    wrote.modified = 104
    #expect(!first.sameAgents(as: SubagentSnapshot(now: 105, agents: [wrote])))
    var done = later
    done.phase = .done
    #expect(!first.sameAgents(as: SubagentSnapshot(now: 105, agents: [done])))
    #expect(!first.sameAgents(as: SubagentSnapshot(now: 105, agents: [])))
}

@Test func lastLinePrefersTheNewestTextOrToolTitle() {
    func state(_ records: [TranscriptRecord]) -> SubagentState {
        var t = Transcript()
        t.append(records)
        return SubagentState(id: "a", meta: nil, modified: 0, phase: .running, transcript: t)
    }
    let bash = TranscriptRecord.toolUse(id: "t", name: "Bash", input: .object(["command": .string("ls")]))
    #expect(state([]).lastLine == nil)
    #expect(state([.assistantText(uuid: "1", text: "\n  \nFirst line\nsecond")]).lastLine == "First line")
    #expect(state([.assistantText(uuid: "1", text: "said"), bash]).lastLine == "Bash · ls")
    #expect(state([bash, .assistantText(uuid: "2", text: "done")]).lastLine == "done")
    // Claude Code's internal report hand-back is not activity: the line before it shows.
    let handback = TranscriptRecord.toolUse(id: "h", name: "SubagentHandback", input: .object([:]))
    #expect(state([.assistantText(uuid: "1", text: "Counted 12 files"), handback]).lastLine == "Counted 12 files")
    #expect(state([handback]).lastLine == nil)
}

@Test func noticeWithTaskIDRoundTrips() throws {
    let item = ChatItem.notice(id: "n1", title: "Done", detail: "d", taskID: "a1")
    let back = try JSONDecoder().decode(ChatItem.self, from: JSONEncoder().encode(item))
    #expect(back == item)
}

@Test func readTimeIsSetOnlyByAnActualRead() async throws {
    let src = MemorySource()
    src.set(dir + "/agent-q1.jsonl", try Fixture.text("subagent-agent.jsonl"))
    src.set(dir + "/agent-q1.meta.json", try Fixture.text("subagent-agent.meta.json"))
    let runner = ListingRunner()
    runner.listing.withLock { $0 = "5000\n1000 agent-q1.jsonl\n" }        // quiet
    let tracker = SubagentTracker(source: src, runner: runner)
    #expect(try await tracker.refresh(session: session, tails: .running).agent(id: "q1")?.transcriptReadAtSec == nil)
    let full = try await tracker.refresh(session: session, tails: .unfinished).agent(id: "q1")
    #expect(full?.transcriptReadAtSec == 5000)
    // A later cheap refresh attaches the cached transcript, with its old read time.
    runner.listing.withLock { $0 = "5100\n1000 agent-q1.jsonl\n" }
    let cached = try await tracker.refresh(session: session, tails: .running).agent(id: "q1")
    #expect(cached?.transcript != nil)
    #expect(cached?.transcriptReadAtSec == 5000)
    #expect(try await tracker.refresh(session: session, tails: .unfinished).agent(id: "q1")?.transcriptReadAtSec == 5100)
}

@Test func unfinishedReadsEveryUnfinishedSubagentUpToTheBudget() async throws {
    func setUp(_ count: Int) -> (MemorySource, SubagentTracker) {
        let src = MemorySource()
        let runner = ListingRunner()
        var listing = "10000\n"
        for i in 0..<count {
            let id = String(format: "u%02d", i)
            listing += "\(i % 2 == 0 ? 9990 - i : 1000 - i) agent-\(id).jsonl\n"   // running and quiet
            src.set(dir + "/agent-\(id).jsonl", "")
            src.set(dir + "/agent-\(id).meta.json", #"{"description":"d","finished":false}"#)
        }
        src.set(dir + "/agent-zz.jsonl", "")
        src.set(dir + "/agent-zz.meta.json", #"{"description":"d","finished":true}"#)
        runner.listing.withLock { $0 = listing + "10 agent-zz.jsonl\n" }
        return (src, SubagentTracker(source: src, runner: runner))
    }
    let (src10, t10) = setUp(10)
    let ten = try await t10.refresh(session: session, tails: .unfinished)
    #expect(ten.agents.filter { $0.phase != .done }.allSatisfy { $0.transcriptReadAtSec == 10000 })
    #expect(Set(src10.reads.withLock { $0.map(\.path).filter { $0.hasSuffix(".jsonl") } }).count == 10)
    #expect(ten.agent(id: "zz")?.transcriptReadAtSec == nil)

    let (_, t30) = setUp(30)
    let thirty = try await t30.refresh(session: session, tails: .unfinished)
    #expect(thirty.agents.count { $0.transcriptReadAtSec == 10000 } == SubagentTracker.metaBudget)
}

@Test func unfinishedReadsEveryListedMetaOnce() async throws {
    let src = MemorySource()
    let runner = ListingRunner()
    var listing = "10000\n"
    for i in 0..<30 {                                    // 30 finished subagents, newest first; "o29" is past the meta budget
        let id = String(format: "o%02d", i)
        listing += "\(5000 - i) agent-\(id).jsonl\n"
        src.set(dir + "/agent-\(id).jsonl", "")
        src.set(dir + "/agent-\(id).meta.json", #"{"description":"d","finished":true}"#)
    }
    runner.listing.withLock { $0 = listing }
    let tracker = SubagentTracker(source: src, runner: runner)
    // The cheap refresh reads only the newest metas: the oldest looks unfinished.
    #expect(try await tracker.refresh(session: session, tails: .running).agent(id: "o29")?.phase == .quiet)
    src.reads.withLock { $0.removeAll() }
    // Before an approval every meta is read, so none of them counts as live.
    let full = try await tracker.refresh(session: session, tails: .unfinished)
    #expect(full.agents.allSatisfy { $0.phase == .done })
    #expect(src.reads.withLock { $0.filter { $0.path.hasSuffix(".meta.json") }.count } == 30 - SubagentTracker.metaBudget)
    // Finished metas are cached: the next approval refresh reads none.
    src.reads.withLock { $0.removeAll() }
    _ = try await tracker.refresh(session: session, tails: .unfinished)
    #expect(src.reads.withLock { $0.filter { $0.path.hasSuffix(".meta.json") }.count } == 0)
}

/// Counts reads in flight.
private final class InFlightSource: TranscriptSource, Sendable {
    let inner: MemorySource
    let state = Mutex<(now: Int, peak: Int)>((0, 0))
    init(_ inner: MemorySource) { self.inner = inner }
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        state.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
        defer { state.withLock { $0.now -= 1 } }
        try await Task.sleep(for: .milliseconds(20))
        return try await inner.read(path: path, offset: offset, limit: limit)
    }
}

@Test func unfinishedTailsAreReadConcurrentlyWithABound() async throws {
    let mem = MemorySource()
    let runner = ListingRunner()
    var listing = "10000\n"
    for i in 0..<20 {
        let id = String(format: "c%02d", i)
        listing += "\(9990 - i) agent-\(id).jsonl\n"
        mem.set(dir + "/agent-\(id).jsonl", "")
        mem.set(dir + "/agent-\(id).meta.json", #"{"description":"d","finished":false}"#)
    }
    runner.listing.withLock { $0 = listing }
    let src = InFlightSource(mem)
    let tracker = SubagentTracker(source: src, runner: runner)
    let snap = try await tracker.refresh(session: session, tails: .unfinished)
    #expect(snap.agents.allSatisfy { $0.transcriptReadAtSec == 10000 })
    let peak = src.state.withLock { $0.peak }
    #expect(peak > 1)
    #expect(peak <= SubagentTracker.readWidth)
}

/// Reads of `agent-h1.*` never return while `hang` is on (only a cancel ends them, as `HCClient.call`'s does);
/// the rest go to `inner`.
private final class HangingSource: TranscriptSource, Sendable {
    let inner: MemorySource
    let hang = Mutex(true)
    let started = Mutex(0)
    let cancelled = Mutex(0)
    init(_ inner: MemorySource) { self.inner = inner }
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        if path.contains("agent-h1."), hang.withLock({ $0 }) {
            started.withLock { $0 += 1 }
            do { try await Task.sleep(for: .seconds(3600)) } catch { cancelled.withLock { $0 += 1 }; throw error }
        }
        return try await inner.read(path: path, offset: offset, limit: limit)
    }
}

/// `op`'s result, or nil when it takes longer than `limit` (the op is left running).
private func within<T: Sendable>(_ limit: Duration, _ op: @escaping @Sendable () async throws -> T) async -> Result<T, Error>? {
    let box = Mutex<Result<T, Error>?>(nil)
    let task = Task { let r = await Result { try await op() }; box.withLock { $0 = r } }
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
        if let r = box.withLock({ $0 }) { return r }
        try? await Task.sleep(for: .milliseconds(10))
    }
    _ = task
    return box.withLock { $0 }
}

private extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}

private func until(_ limit: Duration = .seconds(3), _ condition: () -> Bool) async {
    let end = ContinuousClock.now + limit
    while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
}

/// A read that never returns can't hold up the session's later refreshes: past the deadline the stuck refresh
/// is cancelled (its read sees the cancel) and fails, and the next one runs.
@Test func aStuckReadIsCancelledAtTheDeadlineAndTheNextRefreshRuns() async throws {
    let mem = MemorySource()
    mem.set(dir + "/agent-h1.jsonl", "")
    mem.set(dir + "/agent-h1.meta.json", #"{"description":"d","finished":false}"#)
    let runner = ListingRunner()
    runner.listing.withLock { $0 = "2000\n1999 agent-h1.jsonl\n" }
    let src = HangingSource(mem)
    let tracker = SubagentTracker(source: src, runner: runner, deadline: .milliseconds(300))
    let stuck = Task { try await tracker.refresh(session: session, tails: .unfinished) }
    await until { src.started.withLock { $0 } > 0 }
    src.hang.withLock { $0 = false }                             // later reads answer
    let next = await within(.seconds(3)) { try await tracker.refresh(session: session, tails: .unfinished) }
    let snap = try #require(try next?.get())
    #expect(snap.now == 2000)
    #expect(src.cancelled.withLock { $0 } == 1)
    let first = await within(.seconds(1)) { try await stuck.value }
    #expect(first != nil)
    if case .success = first { Issue.record("the stuck refresh should fail") }
}

/// A caller that goes away (the chat closed) cancels its own refresh's reads.
@Test func cancellingTheCallerCancelsItsRefresh() async throws {
    let mem = MemorySource()
    mem.set(dir + "/agent-h1.jsonl", "")
    mem.set(dir + "/agent-h1.meta.json", #"{"description":"d","finished":false}"#)
    let runner = ListingRunner()
    runner.listing.withLock { $0 = "2000\n1999 agent-h1.jsonl\n" }
    let src = HangingSource(mem)
    let tracker = SubagentTracker(source: src, runner: runner, deadline: .seconds(60))
    let caller = Task { try await tracker.refresh(session: session, tails: .unfinished) }
    await until { src.started.withLock { $0 } > 0 }
    caller.cancel()
    await until { src.cancelled.withLock { $0 } > 0 }
    #expect(src.cancelled.withLock { $0 } == 1)
    let result = await within(.seconds(1)) { try await caller.value }
    #expect(result != nil)
    if case .success = result { Issue.record("the cancelled refresh should fail") }
}
