import Testing
@testable import Herdie
@testable import HerdieCore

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
        source: src, send: { _, _ in }, stop: { _ in "" }, approve: { _, _, _, _ in }))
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
        send: { _, _ in },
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
    var recheck: String?? = .none
}

@MainActor private func blockedModel(_ src: MemorySource, path: String, approve: (@Sendable (String, ApprovalDecision, String?, @Sendable () async throws -> String?) async throws -> Void)? = nil) throws -> (ChatModel, HerdrStore) {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: t1JSON.replacingOccurrences(of: "idle", with: "blocked"))])
    var d = deps(src, path: path)
    if let approve { d.approve = approve }
    return (ChatModel(terminalID: "t1", store: store, deps: d), store)
}

@MainActor @Test func yesIsNotOfferedForParallelOpenCalls() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, toolUseLine("a1", [("toolu_1", "Bash"), ("toolu_2", "Write")]))
    let capture = ApproveCapture()
    let (model, _) = try blockedModel(src, path: path) { _, _, expected, pending in
        capture.expected = .some(expected)
        capture.recheck = .some(try await pending())
    }
    await model.refresh()
    #expect(model.transcript.pendingToolUse == nil)
    #expect(ApproveContent(pending: model.transcript.pendingToolUse).decisions == [.no])
    await model.approve(.yes)
    #expect(capture.expected == .some(nil))
    #expect(capture.recheck == .some(nil))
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
        capture.expected = .some(expected)
        capture.recheck = .some(try await pending())
    }
    await model.refresh()
    #expect(ApproveContent(pending: model.transcript.pendingToolUse).decisions == [.yes, .no])
    await model.approve(.yes)
    #expect(capture.expected == .some("toolu_1"))
    #expect(capture.recheck == .some("toolu_1"))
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
        locate: { _ in located.ref }, source: src, send: { _, _ in }, stop: { _ in "" }, approve: { _, _, _, _ in }))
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
    try await Task.sleep(for: .milliseconds(50))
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
    try await Task.sleep(for: .milliseconds(50))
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
