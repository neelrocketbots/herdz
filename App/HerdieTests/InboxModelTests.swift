import Testing
@testable import Herdie
@testable import HerdieCore

@MainActor private func agent(msg: String, state: String = "working") -> JSONValue {
    .object([
        "address": .string("t1"), "state": .string("live"), "turn": .int(1), "title": .string("Fix bug"),
        "status": .object(["state": .string(state), "app": .string("claude-code"), "msg": .string(msg)]),
        "foreground": .object(["pid": .int(1), "argv": .array([.string("claude")])]),
    ])
}

@MainActor @Test func inboxRegroupsOnlyWhenWhatItShowsChanged() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [agent(msg: "a")])
    let inbox = InboxModel()
    let task = Task { await inbox.run(store: store) }
    for _ in 0..<100 where inbox.groupings == 0 { await Task.yield() }
    #expect(inbox.sections.working.map(\.id) == ["t1"])
    let groupings = inbox.groupings
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("working"), "app": .string("claude-code"), "msg": .string("b")])]))
    for _ in 0..<20 { await Task.yield() }
    #expect(inbox.groupings == groupings)                 // a progress message: no regroup
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 3, data: ["status": .object(["state": .string("blocked"), "app": .string("claude-code")])]))
    for _ in 0..<100 where inbox.sections.needsYou.isEmpty { await Task.yield() }
    #expect(inbox.sections.needsYou.map(\.id) == ["t1"])
    inbox.query = "nothing matches"
    #expect(inbox.sections.isEmpty)
    task.cancel()
}
