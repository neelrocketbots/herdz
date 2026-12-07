import Observation
import Testing
@testable import HerdieCore

private func watch(_ state: String, turn: UInt64 = 1) -> AlertWatch { AlertWatch(state: state, turn: turn) }

@Test func blockedAndFinishedAreAlerts() {
    let old = ["t1": watch("working"), "t2": watch("working"), "t3": watch("idle")]
    let new = ["t1": watch("blocked"), "t2": watch("done"), "t3": watch("idle")]
    #expect(AgentAlerts.changes(from: old, to: new, excluding: nil) == [.blocked("t1"), .finished("t2")])
}

@Test func blockedComesFirst() {
    let old = ["a": watch("working"), "b": watch("idle")]
    let new = ["a": watch("idle"), "b": watch("blocked")]
    #expect(AgentAlerts.changes(from: old, to: new, excluding: nil) == [.blocked("b"), .finished("a")])
}

@Test func noAlertForExcludedChat() {
    #expect(AgentAlerts.changes(from: ["t1": watch("working")], to: ["t1": watch("blocked")], excluding: "t1").isEmpty)
}

@Test func newTerminalsAndStillBlockedNeverAlert() {
    #expect(AgentAlerts.changes(from: [:], to: ["t1": watch("blocked")], excluding: nil).isEmpty)
    #expect(AgentAlerts.changes(from: ["t1": watch("blocked")], to: ["t1": watch("blocked")], excluding: nil).isEmpty)
    // Answered: blocked to working is not "finished".
    #expect(AgentAlerts.changes(from: ["t1": watch("blocked")], to: ["t1": watch("working")], excluding: nil).isEmpty)
}

@Test func snapshotKeepsClaudeAgentsOnly() throws {
    let claude = try JSONValue(parsing: #"{"address":"t1","state":"live","turn":3,"status":{"state":"working","app":"claude-code"},"foreground":{"pid":1,"argv":["claude"]}}"#).decode(Terminal.self)
    let shell = try JSONValue(parsing: #"{"address":"t2","state":"live","turn":0,"foreground":{"pid":2,"argv":["-zsh"]}}"#).decode(Terminal.self)
    #expect(AgentAlerts.snapshot([claude, shell]) == ["t1": AlertWatch(state: "working", turn: 3)])
}

@MainActor @Test func messageOnlyChangeDoesNotYield() async throws {
    let store = HerdrStore()
    let t1: JSONValue = .object([
        "address": .string("t1"), "state": .string("live"), "turn": .int(1),
        "status": .object(["state": .string("working"), "app": .string("claude-code"), "msg": .string("a")]),
        "foreground": .object(["pid": .int(1), "argv": .array([.string("claude")])]),
    ])
    store.applySnapshot(seq: 1, terminals: [t1])
    let stream = store.watchAll { AgentAlerts.snapshot($0.terminals) }
    let reader = Task { @MainActor in
        var seen: [[String: AlertWatch]] = []
        for await v in stream { seen.append(v); if seen.count == 2 { break } }
        return seen
    }
    await Task.yield()
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("working"), "msg": .string("b")])]))
    await Task.yield()
    store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 3, data: ["status": .object(["state": .string("blocked")])]))
    let seen = await reader.value
    #expect(seen.map { $0["t1"]?.state } == ["working", "blocked"])
}

@Test func grownTurnWhileNotWorkingIsFinished() {
    // working to idle coalesced away: the turn grew while we saw idle both times.
    #expect(AgentAlerts.changes(from: ["t1": watch("idle", turn: 1)], to: ["t1": watch("idle", turn: 2)], excluding: nil) == [.finished("t1")])
    #expect(AgentAlerts.changes(from: ["t1": watch("idle", turn: 1)], to: ["t1": watch("working", turn: 2)], excluding: nil).isEmpty)
    #expect(AgentAlerts.changes(from: ["t1": watch("idle", turn: 1)], to: ["t1": watch("idle", turn: 1)], excluding: nil).isEmpty)
}
