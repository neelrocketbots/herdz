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

private func deps(_ src: MemorySource, path: String) -> ChatDeps {
    ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src,
        send: { _, _ in },
        stop: { _ in "stopped" },
        approve: { _, _, _, _ in }
    )
}
