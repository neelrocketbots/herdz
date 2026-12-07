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
