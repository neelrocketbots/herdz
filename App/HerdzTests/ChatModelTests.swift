import Testing
import Foundation
import Observation
@testable import Herdz
@testable import HerdzCore

@MainActor @Test func sendingStateClearsWhenUserRecordAppears() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    model.draft = "ship it"
    await model.send()
    #expect(model.pendingSends == ["ship it"])
    #expect(model.draft.isEmpty)
    src.set(path, #"{"type":"user","uuid":"u1","message":{"content":"ship it"}}"# + "\n")
    await model.refresh()
    #expect(model.pendingSends.isEmpty)
}

@MainActor @Test func sendFailureKeepsDraftAndShowsCopy() async throws {
    let src = MemorySource()
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    var d = deps(src, path: "/x.jsonl")
    d.send = { _, _ in throw ActionError.blocked }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    model.draft = "hello"
    await model.send()
    #expect(model.draft == "hello")
    #expect(model.pendingSends.isEmpty)
    #expect(model.error == "Waiting for approval.")
}

@MainActor @Test func blockedStatusIsVisible() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"blocked","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(model.isBlocked)
    #expect(!model.isWorking)
}

@MainActor @Test func runExitsOnCancelWithoutError() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    let task = Task { await model.run() }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await task.value
    #expect(model.error == nil)
}

private let t1JSON = #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#
private func userLine(_ id: String, _ text: String) -> String {
    #"{"type":"user","uuid":""# + id + #"","message":{"content":""# + text + #""}}"# + "\n"
}

@MainActor @Test func resendingSameTextWaitsForNewRecord() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "ok"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    await model.refresh()
    model.draft = "ok"
    await model.send()
    await model.refresh()
    #expect(model.pendingSends == ["ok"])
    src.set(path, userLine("u1", "ok") + userLine("u2", "ok"))
    await model.refresh()
    #expect(model.pendingSends.isEmpty)
}

@MainActor @Test func identicalPendingSendsNeedTwoRecords() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    model.draft = "go"; await model.send()
    model.draft = "go"; await model.send()
    #expect(model.pendingSends == ["go", "go"])
    src.set(path, userLine("u1", "go"))
    await model.refresh()
    #expect(model.pendingSends == ["go"])
    src.set(path, userLine("u1", "go") + userLine("u2", "go"))
    await model.refresh()
    #expect(model.pendingSends.isEmpty)
}

@MainActor @Test func pidChangeWithoutSessionClearsTranscript() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let flip = ChatModel(terminalID: "t1", store: store, deps: ChatDeps(
        locate: { pid in pid == 42 ? SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) : nil },
        source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in }))
    await flip.refresh()
    #expect(!flip.transcript.items.isEmpty)
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: "42", with: "77"))])
    await flip.refresh()
    #expect(flip.transcript.items.isEmpty)
}

private func deps(_ src: MemorySource, path: String) -> ChatDeps {
    ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src,
        send: { _, _ in nil },
        stop: { _ in "stopped" },
        approve: { _, _, _, _ in }
    )
}

private final class Counter: @unchecked Sendable { var n = 0 }

@MainActor @Test func secondConcurrentApproveIsIgnored() async throws {
    let src = MemorySource()
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"blocked","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let count = Counter()
    var d = deps(src, path: "/x.jsonl")
    d.approve = { _, _, _, _ in count.n += 1; try await Task.sleep(for: .milliseconds(200)) }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    async let first = model.approve(.yes)
    async let second = model.approve(.yes)
    let results = await [first, second]
    #expect(count.n == 1)
    #expect(results.filter { $0 }.count == 1)
    #expect(!model.isAnswering)
}

private func toolUseLine(_ uuid: String, _ calls: [(id: String, name: String)]) -> String {
    let blocks = calls.map { #"{"type":"tool_use","id":""# + $0.id + #"","name":""# + $0.name + #"","input":{}}"# }
    return #"{"type":"assistant","uuid":""# + uuid + #"","message":{"content":["# + blocks.joined(separator: ",") + "]}}\n"
}

private final class ApproveCapture: @unchecked Sendable {
    var expected: String?? = .none
    var recheck: LiveCall? = .none
}

@MainActor private func blockedModel(_ src: MemorySource, path: String, approve: (@Sendable (String, ApprovalDecision, ApprovalExpectation, @Sendable (PromptStamp) async throws -> LiveCall) async throws -> Void)? = nil) throws -> (ChatModel, HerdrStore) {
    let store = HerdrStore()
    // Blocked at 2000 s on the Mac clock; the subagent listing (none) is taken at 2000 s, so it can name the call.
    let blocked = t1JSON.replacingOccurrences(of: "idle", with: "blocked").replacingOccurrences(of: #""turn":1,"#, with: #""turn":1,"status_ms":2000000,"#)
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blocked)])
    var d = deps(src, path: path)
    d.runner = StatusRunner()
    if let approve { d.approve = approve }
    return (ChatModel(terminalID: "t1", store: store, deps: d), store)
}

@MainActor @Test func yesIsNotOfferedForParallelOpenCalls() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash"), ("toolu_2", "Write")]))
    let capture = ApproveCapture()
    let (model, _) = try blockedModel(src, path: path) { _, _, expected, pending in
        capture.expected = .some(expected.toolUseID)
        capture.recheck = .some(try await pending(expected.prompt ?? PromptStamp(statusMs: nil, msg: nil)))
    }
    await model.refresh()
    #expect(model.transcript.pendingToolUse == nil)
    #expect(ApprovalPrompt(pending: model.transcript.pendingToolUse).decisions == [.no])
    await model.approve(.yes)
    #expect(capture.expected == .some(nil))
    #expect(capture.recheck == .some(.unknown))
}

@MainActor @Test func yesIsNotOfferedForAnOpenSubagentCall() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Task")]))
    let (model, _) = try blockedModel(src, path: path)
    await model.refresh()
    #expect(model.transcript.pendingToolUse == nil)
}

@MainActor @Test func singleOpenBashCallIsOfferedYes() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash")]))
    let capture = ApproveCapture()
    let (model, _) = try blockedModel(src, path: path) { _, _, expected, pending in
        capture.expected = .some(expected.toolUseID)
        capture.recheck = .some(try await pending(expected.prompt ?? PromptStamp(statusMs: nil, msg: nil)))
    }
    await model.refresh()
    await model.refreshSubagents(tails: .unfinished)     // the main call is named only once no subagent could be asking
    #expect(ApprovalPrompt(pending: model.transcript.pendingToolUse).decisions == [.yes, .no])
    await model.approve(.yes)
    #expect(capture.expected == .some("toolu_1"))
    #expect(capture.recheck == .some(.named("toolu_1")))
}

private final class Located: @unchecked Sendable { var ref: SessionRef? }

@MainActor @Test func clearedTranscriptDoesNotComeBack() async throws {
    let src = MemorySource()
    let old = "/c/projects/-r/s1.jsonl", new = "/c/projects/-r/s2.jsonl"
    src.set(old, userLine("u1", "old"))
    src.set(new, userLine("u2", "new"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let located = Located()
    located.ref = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: old, updatedAt: nil)
    let model = ChatModel(terminalID: "t1", store: store, deps: ChatDeps(
        locate: { _ in located.ref }, source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in }))
    await model.refresh()
    #expect(model.transcript.items.map(\.id) == ["u1"])
    // New process, no session yet: cleared.
    located.ref = nil
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: "42", with: "77"))])
    await model.refresh()
    #expect(model.transcript.items.isEmpty)
    // Its session appears: only the new conversation, no old items or divider.
    located.ref = SessionRef(configDir: "/c", sessionID: "s2", cwd: "/r", transcriptPath: new, updatedAt: nil)
    await model.refresh()
    #expect(model.transcript.items.map(\.id) == ["u2"])
}

@MainActor @Test func approveErrorIsSeparateAndClearedOnNextApprove() async throws {
    let src = MemorySource()
    let fail = Counter()
    let (model, _) = try blockedModel(src, path: "/x.jsonl") { _, _, _, _ in
        fail.n += 1
        if fail.n == 1 { throw ActionError.unavailable }
        try await Task.sleep(for: .milliseconds(200))
    }
    await model.approve(.no)
    #expect(model.approveError == ActionError.unavailable.message)
    #expect(model.error == nil)
    let second = Task { await model.approve(.no) }
    try await waitUntil { model.isAnswering }
    #expect(model.approveError == nil)
    _ = await second.value
    model.clearApproveError()
    #expect(model.approveError == nil)
}

@MainActor @Test func sheetAppearClearsApproveError() async throws {
    let (model, _) = try blockedModel(MemorySource(), path: "/x.jsonl") { _, _, _, _ in throw ActionError.unavailable }
    await model.approve(.no)
    #expect(model.approveError != nil)
    model.clearApproveError()
    #expect(model.approveError == nil)
}

@MainActor @Test func secondConcurrentStopIsIgnored() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: "idle", with: "working"))])
    let count = Counter()
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.stop = { _ in count.n += 1; try await Task.sleep(for: .milliseconds(200)); return "stopped" }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    async let first: Void = model.stop()
    async let second: Void = model.stop()
    try await waitUntil { model.isStopping }
    #expect(model.isStopping)
    _ = await (first, second)
    #expect(count.n == 1)
    #expect(!model.isStopping)
}

@MainActor @Test func pendingSlashCommandClearsOnCommandRecord() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    model.draft = "/review PR 1"; await model.send()
    #expect(model.pendingSends == ["/review PR 1"])
    src.set(path, userLine("c1", #"<command-name>/review</command-name>\n<command-args>PR 1</command-args>"#))
    await model.refresh()
    #expect(model.pendingSends.isEmpty)
}

private func assistantLines(_ range: ClosedRange<Int>) -> String {
    range.map { #"{"type":"assistant","uuid":"a\#($0)","message":{"content":[{"type":"text","text":"m\#($0)"}]}}"# + "\n" }.joined()
}

private final class LocateCount: @unchecked Sendable { var n = 0 }

@MainActor @Test func firstOpenShowsNewestLinesThenBackfills() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    #expect(model.isLoadingInitial)
    await model.refresh()
    #expect(!model.isLoadingInitial)
    #expect(model.transcript.items.map(\.id) == (421...450).map { "a\($0)#0" })
    #expect(model.hasEarlier)
    await model.backfill()
    #expect(model.transcript.items.count == 430)
    #expect(model.transcript.items.first?.id == "a21#0")
    #expect(!model.isLoadingEarlier)
}

@MainActor @Test func concurrentLoadEarlierCallsShareOnePage() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    await model.refresh()
    let readsBefore = src.reads.withLock { $0.count }
    src.delay.withLock { $0 = .milliseconds(100) }
    async let first = model.loadEarlier()
    async let second = model.loadEarlier()
    try await waitUntil { model.isLoadingEarlier }
    #expect(model.isLoadingEarlier)
    model.topReached()      // a scroll to the top while loading adds nothing
    #expect(await [first, second] == [true, true])
    #expect(!model.isLoadingEarlier)
    #expect(src.reads.withLock { $0.count } == readsBefore + 1)
    #expect(model.transcript.items.count == 230)
}

/// A caller that joined a page finds the slot free once the page is in, so its next call reads the next page.
/// A finished page left in the slot answered again without suspending, and `while hasEarlier { await loadEarlier() }`
/// spun the main actor forever (the page's starter could never run to clear it).
@MainActor @Test(.timeLimit(.minutes(1))) func pageJoinerFindsTheSlotFreeWhenThePageLands() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    await model.refresh()
    src.delay.withLock { $0 = .milliseconds(50) }
    let starter = Task { await model.loadEarlier() }
    try await waitUntil { model.isLoadingEarlier }
    #expect(await model.loadEarlier())          // joins the starter's page
    #expect(!model.isLoadingEarlier)            // the page is in: nothing is loading
    let readsBefore = src.reads.withLock { $0.count }
    #expect(await model.loadEarlier())          // the next page, read now
    #expect(src.reads.withLock { $0.count } == readsBefore + 1)
    #expect(await starter.value)
    #expect(model.transcript.items.count == 430)
}

@MainActor @Test func cachedTranscriptShowsBeforeTheNetworkAnswers() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...100))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    var d = deps(src, path: path)
    d.cache = TranscriptCache(storage: MemoryCacheStorage())
    let first = ChatModel(terminalID: "t1", store: store, deps: d)
    await first.refresh()
    await first.backfill()          // saves the cache when done
    #expect(first.transcript.items.count == 100)

    src.set(path, assistantLines(1...101))
    src.delay.withLock { $0 = .milliseconds(200) }
    let second = ChatModel(terminalID: "t1", store: store, deps: d)
    let opening = Task { await second.refresh() }
    try await waitUntil { !second.isLoadingInitial }
    #expect(!second.isLoadingInitial)
    #expect(second.transcript.items.count == 100)       // from the cache, while the read is in flight
    await opening.value
    #expect(second.transcript.items.count == 101)
    #expect(second.transcript.items.last?.id == "a101#0")
}

@MainActor @Test func missingSessionIsReportedNotBlank() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.locate = { _ in nil }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    #expect(model.phase == .loading)
    await model.refresh()
    #expect(model.phase == .noSession)
    #expect(!model.isLoadingInitial)
}

@MainActor @Test func sessionIsLocatedOncePerTurn() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let count = LocateCount()
    var d = deps(src, path: path)
    d.locate = { _ in
        count.n += 1
        return SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    await model.refresh()
    await model.refresh()
    await model.refresh()
    #expect(count.n == 1)
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: #""turn":1"#, with: #""turn":2"#))])
    await model.refresh()
    #expect(count.n == 2)
}

private final class Flag: @unchecked Sendable { var on = false }

@MainActor @Test func pendingSendClearsWhenAPageLandsWhileItsTailRecordArrives() async throws {
    // The interleaving is up to the scheduler, so try several rounds.
    for round in 0..<25 {
        let src = MemorySource()
        let path = "/c/projects/-r/s1.jsonl"
        let base = assistantLines(1...100)
        src.set(path, base)
        let store = HerdrStore()
        store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
        let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
        await model.refresh()
        model.draft = "ship it"
        await model.send()
        src.set(path, base + userLine("u1", "ship it"))
        async let refreshed: Void = model.refresh()
        async let paged = model.loadEarlier()
        _ = await (refreshed, paged)
        await model.refresh()
        #expect(model.transcript.items.contains { $0.id == "u1" }, "round \(round)")
        #expect(model.pendingSends.isEmpty, "round \(round)")
    }
}

@MainActor @Test func backfillStartsAfterALateSessionAppears() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let found = Flag()
    var d = deps(src, path: path)
    let real = d.locate
    d.locate = { pid in found.on ? try await real(pid) : nil }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    let running = Task { await model.run() }
    try await waitUntil { model.phase == .noSession }
    #expect(model.phase == .noSession)
    found.on = true
    await model.refresh()           // Retry
    try await waitUntil { model.transcript.items.count >= 430 }
    running.cancel()
    await running.value
    #expect(model.transcript.items.count == 430)
}

@MainActor @Test func staysLoadingUntilTheTerminalHasAForegroundProcess() async throws {
    let store = HerdrStore()
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    await model.refresh()
    #expect(model.phase == .loading)
}

/// What the main actor (and so a SwiftUI update) can see each time `transcript` changes.
@MainActor private final class PublishLog {
    struct Seen: Equatable { var items: Int; var phase: ChatModel.Phase; var pending: Int }
    var seen: [Seen] = []
    let model: ChatModel
    init(_ model: ChatModel) { self.model = model; watch() }
    func watch() {
        withObservationTracking { _ = model.transcript } onChange: { [weak self] in
            // onChange runs before the change lands; this runs at the model's next suspension point,
            // which is when SwiftUI could render.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.seen.append(Seen(items: self.model.transcript.items.count, phase: self.model.phase,
                                      pending: self.model.pendingSends.count))
                self.watch()
            }
        }
    }
}

@MainActor @Test func refreshPublishesItemsPhaseAndPendingTogether() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u0", "hi"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    let log = PublishLog(model)
    await model.refresh()
    await Task.yield()
    // First open: the messages never show while the phase still says loading.
    #expect(log.seen.first == .init(items: 1, phase: .loaded, pending: 0))

    model.draft = "ship it"
    await model.send()
    src.set(path, userLine("u0", "hi") + userLine("u1", "ship it"))
    await model.refresh()
    await Task.yield()
    // The sent message never shows twice (its record plus the "Sending…" bubble).
    #expect(log.seen.last == .init(items: 2, phase: .loaded, pending: 0))
}

@MainActor @Test func restoredCachePublishesWithLoadedPhase() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...40))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    var d = deps(src, path: path)
    d.cache = TranscriptCache(storage: MemoryCacheStorage())
    let first = ChatModel(terminalID: "t1", store: store, deps: d)
    await first.refresh()
    await first.backfill()
    src.delay.withLock { $0 = .milliseconds(200) }
    let second = ChatModel(terminalID: "t1", store: store, deps: d)
    let log = PublishLog(second)
    await second.refresh()
    await Task.yield()
    #expect(!log.seen.isEmpty)
    #expect(log.seen.allSatisfy { $0.items == 0 || $0.phase == .loaded })
}

@Test func wholesaleReplaceIsDetectedOnlyWhenTheHeldRowIsGone() {
    #expect(ChatScroll.replacedWholesale(trackedTopID: "a", newIDs: ["b", "c"]))
    #expect(!ChatScroll.replacedWholesale(trackedTopID: "a", newIDs: ["z", "a", "c"]))
    #expect(!ChatScroll.replacedWholesale(trackedTopID: nil, newIDs: ["b"]))
    #expect(ChatScroll.replacedWholesale(trackedTopID: "a", newIDs: []))
}

@Test func viewportPastTheEndIsDetected() {
    // Content 15138, viewport 700, bottom inset 100: the furthest offset is 14538.
    #expect(!ChatScroll.isPastEnd(offsetY: 14538, contentHeight: 15138, viewportHeight: 700, insetBottom: 100))
    #expect(ChatScroll.isPastEnd(offsetY: 15196, contentHeight: 15138, viewportHeight: 700, insetBottom: 100))
    #expect(!ChatScroll.isPastEnd(offsetY: 0, contentHeight: 300, viewportHeight: 700, insetBottom: 0))
    #expect(!ChatScroll.isPastEnd(offsetY: 50, contentHeight: 0, viewportHeight: 700, insetBottom: 0))
}

@Test func onlyTheUserScrollsTheChatAway() {
    // The user dragged or flung and the end is out of sight: scrolled away, no re-pin.
    #expect(ChatScroll.settle(userMoved: true, atBottom: false, scrolledAway: false) == .init(scrolledAway: true, repin: false))
    #expect(ChatScroll.settle(userMoved: true, atBottom: true, scrolledAway: true) == .init(scrolledAway: false, repin: false))
    // A scroll to the end that stopped short (a new row measured taller than estimated) is not the user
    // leaving: the chat keeps following, and goes the rest of the way.
    #expect(ChatScroll.settle(userMoved: false, atBottom: false, scrolledAway: false) == .init(scrolledAway: false, repin: true))
    #expect(ChatScroll.settle(userMoved: false, atBottom: true, scrolledAway: false) == .init(scrolledAway: false, repin: false))
    // Already scrolled away (the user left it there): a programmatic scroll changes nothing.
    #expect(ChatScroll.settle(userMoved: false, atBottom: false, scrolledAway: true) == .init(scrolledAway: true, repin: false))
}

@Test func approveHandoffNeverPresentsTwoSheets() {
    #expect(ApproveHandoff.decide(blocked: true, previewOpen: false) == .present)
    #expect(ApproveHandoff.decide(blocked: true, previewOpen: true) == .closePreviewThenPresent)
    #expect(ApproveHandoff.decide(blocked: false, previewOpen: true) == .dismiss)
    #expect(ApproveHandoff.shouldPresentAfterDelay(blocked: true, previewOpen: false))
    #expect(!ApproveHandoff.shouldPresentAfterDelay(blocked: true, previewOpen: true))
    #expect(!ApproveHandoff.shouldPresentAfterDelay(blocked: false, previewOpen: false))
}

@Test func previewContextFallsBackToForegroundCwd() {
    let session = SessionRef(configDir: "/Users/me/.claude", sessionID: "s", cwd: "/r", transcriptPath: "/t", updatedAt: nil)
    let withSession = ChatModel.previewContext(session: session, foregroundCwd: "/other")
    #expect(withSession?.cwd == "/r" && withSession?.home == "/Users/me")
    let fallback = ChatModel.previewContext(session: nil, foregroundCwd: "/Users/me/proj")
    #expect(fallback?.cwd == "/Users/me/proj" && fallback?.home == "/Users/me")
    #expect(ChatModel.previewContext(session: nil, foregroundCwd: "/srv/app")?.home == "/")
    #expect(ChatModel.previewContext(session: nil, foregroundCwd: nil) == nil)
    #expect(ChatModel.previewContext(session: nil, foregroundCwd: "") == nil)
}

@MainActor @Test func trailingButtonIsTheMicUntilThereIsSomethingToSend() {
    typealias M = TrailingButton.Mode
    #expect(TrailingButton.mode(sending: true, draft: "") == M.sending)
    #expect(TrailingButton.mode(sending: false, draft: "hi") == M.send)
    #expect(TrailingButton.mode(sending: false, draft: "  ") == M.mic)
    #expect(TrailingButton.mode(sending: false, draft: "") == M.mic)
    // Typing while dictating can't swap the mic out from under the finger.
    #expect(TrailingButton.mode(sending: false, draft: "hi", dictating: true) == M.mic)
}

@MainActor @Test func tapGuardArmsOnlyAroundSending() {
    #expect(!TrailingButton.armsTapGuard(from: .mic, to: .send))
    #expect(!TrailingButton.armsTapGuard(from: .send, to: .mic))
    #expect(!TrailingButton.armsTapGuard(from: .send, to: .send))
    #expect(TrailingButton.armsTapGuard(from: .send, to: .sending))
    #expect(TrailingButton.armsTapGuard(from: .sending, to: .mic))
    #expect(TrailingButton.armsTapGuard(from: .sending, to: .send))
}

@Test func stopIgnoresTapsJustAfterClaudeStartsWorking() {
    let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    #expect(!StopGuard.allows(now: t0.addingTimeInterval(0.3), workingSince: t0))
    #expect(StopGuard.allows(now: t0.addingTimeInterval(0.6), workingSince: t0))
    #expect(StopGuard.allows(now: t0, workingSince: nil))
}

@Test func unseenBadgeCountsOnlyAssistantAndUserMessages() {
    let items: [ChatItem] = [
        .assistant(id: "a1", text: "x"), .tool(ToolCall(id: "t1", name: "Bash", input: .object([:]), result: nil)),
        .thinking(id: "th", text: ""), .assistant(id: "a2", text: "y"), .user(id: "u1", text: "z", imageCount: 0),
        .notice(id: "n", title: "t", detail: nil),
    ]
    #expect(ChatScroll.unseenCount(items: items, lastSeenID: "a1") == 2)
    #expect(ChatScroll.unseenCount(items: items, lastSeenID: "n") == 0)
    #expect(ChatScroll.unseenCount(items: items, lastSeenID: "gone") == 0)
    #expect(ChatScroll.unseenCount(items: items, lastSeenID: nil) == 0)
}

@MainActor @Test func sendingFlagCoversOnlyTheWrite() async throws {
    let src = MemorySource()
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: "/x.jsonl"))
    model.draft = "hello"
    #expect(!model.isSending)
    await model.send()
    #expect(!model.isSending)
    #expect(model.pendingSends == ["hello"])   // bubble stays until the transcript shows it
}

/// Waits until `src` has seen no read for `quiet` (at most `timeout`): whatever a run started has finished.
@MainActor private func waitForQuietReads(_ src: MemorySource, quiet: Duration = .milliseconds(300), timeout: Duration = .seconds(20)) async throws {
    let deadline = ContinuousClock.now + timeout
    var count = src.reads.withLock { $0.count }
    var since = ContinuousClock.now
    while ContinuousClock.now < deadline, ContinuousClock.now - since < quiet {
        try await Task.sleep(for: .milliseconds(10))
        let now = src.reads.withLock { $0.count }
        if now != count { count = now; since = .now }
    }
    #expect(ContinuousClock.now - since >= quiet, "reads never went quiet")
}

/// Polls `condition` until it holds or `timeout` passes; no fixed sleeps ordering the steps.
@MainActor private func waitUntil(timeout: Duration = .seconds(20), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
}

@MainActor @Test(.timeLimit(.minutes(1))) func overlappingRunsDoNotStopEachOthersBackfill() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    src.delay.withLock { $0 = .milliseconds(150) }
    let run1 = Task { await model.run() }
    try await waitUntil { model.phase == .loaded }
    run1.cancel()                   // popped while a backfill page is in flight
    let run2 = Task { await model.run() }   // re-pushed
    await run1.value
    try await waitUntil { model.transcript.items.count >= 430 }
    run2.cancel()
    await run2.value
    #expect(model.transcript.items.count == 430)
}

@MainActor @Test func unreadPromptIsReadAgainThenGivenUp() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))                    // blocked, but no tool_use written yet
    let (model, _) = try blockedModel(src, path: path)
    await model.refresh()                                  // first sees the agent blocked
    let start = ContinuousClock.now
    model.updatePromptRead(now: start)
    #expect(model.isReadingPrompt)
    #expect(ApprovalPrompt(pending: model.transcript.pendingToolUse, isReading: model.isReadingPrompt).status == .reading)
    model.updatePromptRead(now: start + .seconds(9))
    #expect(model.isReadingPrompt)
    model.updatePromptRead(now: start + .seconds(10))
    #expect(!model.isReadingPrompt)
    #expect(ApprovalPrompt(pending: model.transcript.pendingToolUse, isReading: model.isReadingPrompt).decisions == [.no])
}

@MainActor @Test func promptThatArrivesLateIsShown() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let (model, _) = try blockedModel(src, path: path)
    await model.refresh()
    #expect(model.isReadingPrompt)
    src.set(path, userLine("u1", "hi") + toolUseLine("a1", [("toolu_1", "Bash")]))
    await model.refresh()
    await model.refreshSubagents(tails: .unfinished)
    #expect(!model.isReadingPrompt)
    #expect(ApprovalPrompt(pending: model.transcript.pendingToolUse, isReading: model.isReadingPrompt).decisions == [.yes, .no])
}

@MainActor @Test func pollingRereadsAnUnreadPrompt() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let (model, _) = try blockedModel(src, path: path)
    let running = Task { await model.run() }
    try await waitUntil { model.isReadingPrompt }
    #expect(model.isReadingPrompt)
    src.set(path, userLine("u1", "hi") + toolUseLine("a1", [("toolu_1", "Bash")]))
    // Within one poll tick (1.5 s), nothing else changed.
    try await waitUntil(timeout: .milliseconds(1_500)) { model.transcript.pendingToolUse?.id == "toolu_1" }
    #expect(model.transcript.pendingToolUse?.id == "toolu_1")
    running.cancel()
    await running.value
}

@MainActor @Test func answeredPromptLeavesANote() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash")]))
    let (model, _) = try blockedModel(src, path: path)
    await model.refresh()
    #expect(await model.approve(.yes))
    #expect(model.answerNote?.text == "Allowed · waiting for Claude")
    model.clearAnswerNote()
    #expect(model.answerNote == nil)
}

@MainActor @Test func repeatedAnswerGetsAFreshNote() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash")]))
    let (model, _) = try blockedModel(src, path: path)
    await model.refresh()
    #expect(await model.approve(.yes))
    let first = try #require(model.answerNote)
    #expect(await model.approve(.yes))
    let second = try #require(model.answerNote)
    // Same words, new id: the haptic and the note's timer key on the id, so the repeat buzzes and restarts.
    #expect(second.text == first.text)
    #expect(second.id != first.id)
}

@MainActor @Test func callAwaitingApprovalWaitsForYou() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash")]))
    let (model, store) = try blockedModel(src, path: path)
    await model.refresh()
    #expect(model.awaitingToolID == "toolu_1")
    let call = try #require(model.transcript.pendingToolUse)
    let state = ToolState(call, agentWorking: model.isWorking, awaitingApproval: call.id == model.awaitingToolID)
    #expect(StateSymbol(state) == .needsYou)
    #expect(state.spoken == "Waiting for you")
    // No longer blocked (answered, or interrupted): the open call is no longer waiting.
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: t1JSON)])
    model.syncAgent()
    #expect(model.awaitingToolID == nil)
    #expect(StateSymbol(ToolState(call, agentWorking: false, awaitingApproval: call.id == model.awaitingToolID)) == .stopped)
}

@MainActor @Test func noLinkIsNotConnectedRatherThanNoSession() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.locate = { _ in throw ActionError.offline }
    d.send = { _, _ in throw ActionError.offline }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    await model.refresh()
    #expect(model.phase == .loaded)
    #expect(model.error == "Not connected to your Mac. Reconnecting…")
    model.draft = "hello"
    await model.send()
    #expect(model.draft == "hello")
}

@MainActor @Test func statusMessagesDoNotTouchTheChatButATurnRefreshes() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    let running = Task { await model.run() }
    // Quiet first: the first refresh, the backfill and the forced status read have all finished reading.
    try await waitUntil { model.transcript.items.map(\.id) == ["u1"] }
    try await waitForQuietReads(src)
    let agentBefore = model.agent
    let readsBefore = src.reads.withLock { $0.count }
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("idle"), "app": .string("claude-code"), "msg": .string("Thinking about it")])]))
    try await Task.sleep(for: .milliseconds(200))                    // idle: no poll reads in this window either
    #expect(model.agent == agentBefore)                              // no new value, no re-render
    #expect(src.reads.withLock { $0.count } == readsBefore)          // and no read
    src.set(path, userLine("u1", "hi") + userLine("u2", "more"))
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 3, data: ["turn": .int(2)]))
    try await waitUntil(timeout: .milliseconds(1200)) { model.transcript.items.map(\.id) == ["u1", "u2"] }   // under the 1.5 s poll
    #expect(model.transcript.items.map(\.id) == ["u1", "u2"])
    running.cancel()
    await running.value
}

@MainActor @Test func blockedEventShowsWithoutAPoll() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    let running = Task { await model.run() }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!model.isBlocked)
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("blocked")])]))
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.isBlocked)
    #expect(model.agent.statusText == "Needs you")
    running.cancel()
    await running.value
}

@MainActor @Test func cwdComesFromTheAgentStateWithoutASession() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.locate = { _ in nil }
    let model = ChatModel(terminalID: "t1", store: store, deps: d)
    let running = Task { await model.run() }
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.previewCwd == nil)
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["foreground": .object(["pid": .int(42), "argv": .array([.string("claude")]), "cwd": .string("/Users/me/r")])]))
    try await Task.sleep(for: .milliseconds(100))
    #expect(model.agent.cwd == "/Users/me/r")
    #expect(model.previewCwd == "/Users/me/r")
    running.cancel()
    await running.value
}

@MainActor @Test func doneEventGetsOneTrailingRead() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, userLine("u1", "hi"))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: "idle", with: "working"))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    let running = Task { await model.run() }
    try await Task.sleep(for: .milliseconds(200))
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("done")])]))
    try await Task.sleep(for: .milliseconds(200))
    // Claude's last line lands after Herdr's done event: the next poll tick still reads it.
    src.set(path, userLine("u1", "hi") + userLine("u2", "last"))
    try await Task.sleep(for: .milliseconds(1_800))
    #expect(model.transcript.items.map(\.id) == ["u1", "u2"])
    running.cancel()
    await running.value
}

@MainActor @Test(.timeLimit(.minutes(1))) func concurrentBackfillStartsShareOneTask() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, assistantLines(1...450))
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(src, path: path))
    await model.refresh()                       // no run yet: no backfill
    src.delay.withLock { $0 = .milliseconds(100) }
    let running = Task { await model.run() }
    try await waitUntil { model.activeRuns == 1 }
    // Both pass the empty-slot check before either fills it (the check awaits the reader).
    async let a: Void = model.startBackfillIfNeeded()
    async let b: Void = model.startBackfillIfNeeded()
    _ = await (a, b)
    running.cancel()
    await running.value
    // The run's end stopped the only backfill: nothing keeps paging once it's gone.
    let after = model.transcript.items.count
    try await Task.sleep(for: .milliseconds(600))
    #expect(model.transcript.items.count == after)
}

private final class SeenLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

@MainActor private func runBriefly(_ model: ChatModel) async throws {
    let task = Task { await model.run() }
    try await Task.sleep(for: .milliseconds(200))
    task.cancel()
    await task.value
}

@MainActor @Test func openingAChatMarksItsTurnSeen() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":5,"labels":{"herdr.seen":"3"},"status":{"state":"done","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let seen = SeenLog()
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.markSeen = { t in seen.add("\(t.address)@\(t.turn)") }
    try await runBriefly(ChatModel(terminalID: "t1", store: store, deps: d))
    #expect(seen.all == ["t1@5"])
}

@MainActor @Test func aWorkingChatIsNotMarkedSeen() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":5,"status":{"state":"working","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let seen = SeenLog()
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.markSeen = { t in seen.add(t.address) }
    try await runBriefly(ChatModel(terminalID: "t1", store: store, deps: d))
    #expect(seen.all.isEmpty)
}

@MainActor @Test func alreadySeenChatWritesNothing() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":5,"labels":{"herdr.seen":"5"},"status":{"state":"done","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let seen = SeenLog()
    var d = deps(MemorySource(), path: "/x.jsonl")
    d.markSeen = { t in seen.add(t.address) }
    try await runBriefly(ChatModel(terminalID: "t1", store: store, deps: d))
    #expect(seen.all.isEmpty)
}

@MainActor @Test func chatKnowsItsSpace() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    store.setLayout(try HerdrLayout(doc: JSONValue(parsing: #"{"spaces":[{"id":"spA","name":"","folder":"/r","tabs":[{"id":"tb1","name":"","root":{"id":"tb1","type":"row","children":[{"id":"p1","type":"block","content":{"terminal":"t1"}}]}}]}]}"#)))
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(model.spaceID == "spA")
}

@MainActor @Test func chatOutsideAnySpaceHasNoSpaceLink() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(model.spaceID == nil)
}

// MARK: - The approve sheet opens by itself once per prompt (B4) and never offline (B5)

private func blockedJSON(statusMs: Int, msg: String = "approve Bash: ls") -> String {
    #"{"address":"t1","state":"live","turn":1,"status_ms":\#(statusMs),"status":{"state":"blocked","app":"claude-code","msg":"\#(msg)"},"foreground":{"pid":42,"argv":["claude"]}}"#
}

@MainActor @Test func approveSheetAutoPresentsOncePerPrompt() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(model.claimAutoPresent(online: true))
    // Back to the chat (a Space pushed and popped): the same prompt doesn't pop the sheet again.
    #expect(!model.claimAutoPresent(online: true))
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 2_000))])
    model.syncAgent()
    #expect(model.claimAutoPresent(online: true))
    #expect(!model.claimAutoPresent(online: true))
}

/// A prompt that came while you typed doesn't open the sheet; you open it with the bar (or Review) and put it off with
/// Later. That counts as shown: a reconnect (back from the background) or Back must not pop it again. The next prompt does.
@MainActor @Test func openingTheSheetByHandSpendsTheAutoPresent() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    model.approveSheetShown()                                // the bar, then Later
    #expect(!model.claimAutoPresent(online: true))           // back online after the app was away
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 2_000))])
    model.syncAgent()
    #expect(model.claimAutoPresent(online: true))            // a new prompt still opens it
}

@MainActor @Test func reviewFromTheInboxOpensTheSheetOnce() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(!model.takeReviewRequest())
    model.requestReview()
    #expect(model.takeReviewRequest())
    #expect(!model.takeReviewRequest())
}

/// Review tapped for a prompt already answered on the Mac: the request goes with it, so the next prompt doesn't open
/// the sheet as if Review had been tapped for it (Settings › Open Approve off, or while typing).
@MainActor @Test func aReviewForAnAnsweredPromptDoesNotCarryOver() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    model.requestReview()
    #expect(!model.takeReviewRequest())                     // the chat came up: nothing to review
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 2_000))])
    model.syncAgent()
    #expect(!model.takeReviewRequest())                     // a later prompt: not reviewed by that tap
}

@MainActor @Test func approveSheetNeverAutoPresentsOffline() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(!model.claimAutoPresent(online: false))
    // Not spent while offline: once back, it still opens for this prompt.
    #expect(model.claimAutoPresent(online: true))
}

@MainActor @Test func approveSheetDoesNotAutoPresentWhenNotBlocked() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON)])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(!model.claimAutoPresent(online: true))
}

/// Prompt A dismissed, then prompt B straight after (no unblock in between): B opens the sheet again; A's stamp seen
/// again doesn't.
@MainActor @Test func nextPromptWithoutUnblockClaimsAgain() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000, msg: "approve Bash: a"))])
    let model = ChatModel(terminalID: "t1", store: store, deps: deps(MemorySource(), path: "/x.jsonl"))
    #expect(model.claimAutoPresent(online: true))           // A, then dismissed with Later
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 1_000, msg: "approve Bash: a"))])
    model.syncAgent()
    #expect(!model.claimAutoPresent(online: true))          // same stamp: still A
    store.applySnapshot(seq: 3, terminals: [try JSONValue(parsing: blockedJSON(statusMs: 3_000, msg: "approve Bash: b"))])
    model.syncAgent()
    #expect(model.isBlocked)
    #expect(model.blockedPrompt == PromptStamp(statusMs: 3_000, msg: "approve Bash: b"))
    #expect(model.claimAutoPresent(online: true))           // B
}
