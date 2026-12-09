import Observation
import Testing
@testable import HerdieCore

private func terminal(_ a: String, state: String = "idle", turn: Int64 = 1, msg: String = "") -> JSONValue {
    .object([
        "address": .string(a), "state": .string("live"), "turn": .int(turn),
        "status": .object(["state": .string(state), "app": .string("claude-code"), "msg": .string(msg)]),
        "foreground": .object(["pid": .int(42), "argv": .array([.string("claude")])]),
    ])
}

@MainActor @Test func eventUpdatesOnlyItsTerminalInPlace() {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [terminal("t1"), terminal("t2"), terminal("t3")])
    store.apply(HerdrEvent(type: "status", terminal: "t2", seq: 2, data: ["status": .object(["state": .string("working")])]))
    #expect(store.terminals.map(\.address) == ["t1", "t2", "t3"])
    #expect(store.terminal("t2")?.status?.state == "working")
    #expect(store.terminal("t1")?.status?.state == "idle")
    store.apply(HerdrEvent(type: "created", terminal: "t4", seq: 3, data: ["state": .string("live")]))
    store.apply(HerdrEvent(type: "removed", terminal: "t1", seq: 4, data: [:]))
    #expect(store.terminals.map(\.address) == ["t2", "t3", "t4"])
}

@MainActor @Test func eventThatChangesNothingDoesNotNotify() {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [terminal("t1")])
    let fired = Flag()
    withObservationTracking { _ = store.terminals } onChange: { fired.set() }
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["turn": .int(1)]))    // same turn
    store.apply(HerdrEvent(type: "doc", terminal: nil, seq: 3, data: [:]))
    #expect(!fired.isSet)
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 4, data: ["turn": .int(2)]))
    #expect(fired.isSet)
}

@MainActor @Test func undecodableTerminalAppearsInOrderOnceItDecodes() {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [terminal("t1"), .object(["address": .string("t2"), "turn": .string("bad")]), terminal("t3")])
    #expect(store.terminals.map(\.address) == ["t1", "t3"])
    store.apply(HerdrEvent(type: "status", terminal: "t2", seq: 2, data: ["turn": .int(5)]))
    #expect(store.terminals.map(\.address) == ["t1", "t2", "t3"])
}

@MainActor @Test func watchYieldsOnlyWhenTheMappedValueChanges() async {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [terminal("t1"), terminal("t2")])
    let stream = store.watch("t1") { ChatAgentState($0) }
    var states = stream.makeAsyncIterator()
    #expect(await states.next()?.state == "idle")
    store.apply(HerdrEvent(type: "status", terminal: "t2", seq: 2, data: ["status": .object(["state": .string("working")])]))
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 3, data: ["status": .object(["state": .string("working"), "msg": .string("Running tests · 1")])]))
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 4, data: ["status": .object(["state": .string("working"), "msg": .string("Running tests · 2")])]))
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 5, data: ["status": .object(["state": .string("blocked")])]))
    // Other terminals and message-only changes are not new values; the newest value wins in the buffer.
    let next = await states.next()
    #expect(next?.state == "working" || next?.state == "blocked")
    if next?.state == "working" { #expect(await states.next()?.state == "blocked") }
}

@Test func agentStateRefreshesOnTurnStatusOrProcessOnly() throws {
    func state(_ json: String) throws -> ChatAgentState { ChatAgentState(try JSONValue(parsing: json).decode(Terminal.self)) }
    let base = try state(#"{"address":"t1","turn":1,"status":{"state":"working","msg":"a"},"foreground":{"pid":42}}"#)
    #expect(base.isWorking)
    #expect(base.statusText == "Working")
    #expect(!(try state(#"{"address":"t1","turn":1,"status":{"state":"working","msg":"b"},"foreground":{"pid":42}}"#)).needsRefresh(since: base))
    #expect(try state(#"{"address":"t1","turn":2,"status":{"state":"working"},"foreground":{"pid":42}}"#).needsRefresh(since: base))
    #expect(try state(#"{"address":"t1","turn":1,"status":{"state":"blocked"},"foreground":{"pid":42}}"#).needsRefresh(since: base))
    #expect(try state(#"{"address":"t1","turn":1,"status":{"state":"working"},"foreground":{"pid":77}}"#).needsRefresh(since: base))
    let moved = try state(#"{"address":"t1","turn":1,"status":{"state":"working"},"foreground":{"pid":42,"cwd":"/r"}}"#)
    #expect(moved.cwd == "/r")
    #expect(!moved.needsRefresh(since: base))          // a cwd change is a new value, not a new transcript
    #expect(ChatAgentState(nil) == ChatAgentState(nil))
    #expect(!ChatAgentState(nil).exists)
}

@MainActor @Test func waitingForASpaceEndsWhenItIsLaidOut() async throws {
    let store = HerdrStore()
    let doc = try JSONValue(parsing: #"{"spaces":[{"id":"sp1","name":"","folder":"/a","tabs":[]}]}"#)
    let waiter = Task { await store.waitForSpace("sp1", timeout: .seconds(5)) }
    try await Task.sleep(for: .milliseconds(50))
    store.setLayout(try HerdrLayout(doc: doc))
    #expect(await waiter.value)
    #expect(await store.waitForSpace("sp1", timeout: .milliseconds(10)))      // already there
}

@MainActor @Test func waitingForASpaceGivesUpAtTheTimeout() async {
    let store = HerdrStore()
    #expect(await store.waitForSpace("nope", timeout: .milliseconds(50)) == false)
    #expect(await store.waitForSpace("", timeout: .seconds(5)) == false)
}
