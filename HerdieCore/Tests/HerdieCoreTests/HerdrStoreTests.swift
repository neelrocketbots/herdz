import Testing
@testable import HerdieCore

@MainActor
struct HerdrStoreTests {
    func snapshotStore() throws -> HerdrStore {
        let s = HerdrStore()
        s.applySnapshot(seq: 100, terminals: [try Fixture.json("terminal-claude.json"), try Fixture.json("terminal-shell.json")])
        return s
    }

    func status(_ state: String) -> JSONValue {
        .object(["app": .string("claude-code"), "state": .string(state), "msg": .string("m")])
    }

    @Test func snapshotLoadsTerminalsInOrder() throws {
        let s = try snapshotStore()
        #expect(s.terminals.map(\.address) == ["t16", "t2v"])
        #expect(s.agents.map(\.address) == ["t16"])
        #expect(s.seq == 100)
    }

    @Test func eventPatchesTerminal() throws {
        let s = try snapshotStore()
        #expect(s.apply(HerdrEvent(type: "status", terminal: "t16", seq: 101, data: ["status": status("blocked")])))
        #expect(s.terminal("t16")?.status?.phase == .blocked)
        #expect(s.groups.needsYou.map(\.address) == ["t16"])
    }

    /// hc sends the new foreground itself as `data` (captured 2.1.339: zsh in t5k started `claude`).
    @Test func foregroundEventReplacesForegroundOnly() throws {
        let s = try snapshotStore()
        let data: [String: JSONValue] = [
            "argv": .array([.string("claude")]), "cwd": .string("/Users/neel/Dev/herdie"),
            "name": .string("2.1.339"), "pid": .int(47307),
        ]
        #expect(s.apply(HerdrEvent(type: "foreground", terminal: "t2v", seq: 101, data: data)))
        let t = try #require(s.terminal("t2v"))
        #expect(t.foreground?.pid == 47307)
        #expect(t.foreground?.argv == ["claude"])
        #expect(t.isClaudeAgent)
        // The terminal's own fields are untouched.
        #expect(t.argv == ["/bin/zsh", "-l"])
        #expect(t.cwd == "/Users/neel/Dev")
        #expect(t.name == nil)
    }

    /// `finished` carries no `state`; the terminal is no longer live and runs nothing.
    @Test func finishedEventEndsTerminal() throws {
        let s = try snapshotStore()
        let data: [String: JSONValue] = [
            "exit_code": .int(0), "finished_ms": .int(1796622860818), "reason": .string("exited"), "signal": .null,
        ]
        #expect(s.apply(HerdrEvent(type: "finished", terminal: "t16", seq: 101, data: data)))
        let t = try #require(s.terminal("t16"))
        #expect(!t.isLive)
        #expect(t.foreground == nil)
        #expect(s.agents.isEmpty)
    }

    /// A `turn` event's `state` is the turn's outcome, not the terminal's lifecycle (captured: `{"state":"done","turn":1}`).
    @Test func turnEventKeepsTerminalLive() throws {
        let s = try snapshotStore()
        #expect(s.apply(HerdrEvent(type: "turn", terminal: "t16", seq: 101, data: ["state": .string("done"), "turn": .int(9)])))
        let t = try #require(s.terminal("t16"))
        #expect(t.isLive)
        #expect(t.turn == 9)
        #expect(s.agents.map(\.address) == ["t16"])
    }

    @Test func removedEventDropsTerminal() throws {
        let s = try snapshotStore()
        s.apply(HerdrEvent(type: "removed", terminal: "t2v", seq: 101, data: [:]))
        #expect(s.terminals.map(\.address) == ["t16"])
    }

    @Test func unknownTerminalEventCreatesIt() throws {
        let s = try snapshotStore()
        s.apply(HerdrEvent(type: "created", terminal: "t99", seq: 101, data: [
            "state": .string("live"), "labels": .object([:]), "status": status("working"),
        ]))
        #expect(s.terminal("t99")?.status?.phase == .working)
        #expect(s.groups.working.map(\.address) == ["t99"])
    }

    // Review Focus 2: stale events after a resync are ignored.
    @Test func staleEventsAfterResyncAreIgnored() throws {
        let s = try snapshotStore()
        s.applySnapshot(seq: 200, terminals: [try Fixture.json("terminal-claude.json")])
        #expect(!s.apply(HerdrEvent(type: "status", terminal: "t16", seq: 150, data: ["status": status("blocked")])))
        #expect(!s.apply(HerdrEvent(type: "status", terminal: "t16", seq: 200, data: ["status": status("blocked")])))
        #expect(s.terminal("t16")?.status?.phase == .done)
        #expect(s.apply(HerdrEvent(type: "status", terminal: "t16", seq: 201, data: ["status": status("blocked")])))
    }

    // Review Focus 3: agent exits back to a shell → leaves the inbox.
    @Test func agentExitingLeavesInbox() throws {
        let s = try snapshotStore()
        s.apply(HerdrEvent(type: "status", terminal: "t16", seq: 101, data: [
            "status": .null,
            "foreground": .object(["argv": .array([.string("-zsh")]), "cwd": .string("/Users/neel/Dev"), "name": .string("zsh"), "pid": .int(77)]),
        ]))
        #expect(s.agents.isEmpty)
        #expect(s.groups == AgentGroups(needsYou: [], working: [], done: [], idle: []))
    }

    @Test func doneIsUnseenUntilHerdrSeenCatchesUp() throws {
        let s = try snapshotStore()   // t16: done, turn 251, herdr.seen 251
        #expect(s.groups.done.isEmpty)
        #expect(s.groups.idle.map(\.address) == ["t16"])
        s.apply(HerdrEvent(type: "turn", terminal: "t16", seq: 101, data: ["turn": .int(252)]))
        #expect(s.groups.done.map(\.address) == ["t16"])
        s.apply(HerdrEvent(type: "labels", terminal: "t16", seq: 102, data: ["labels": .object([
            "herdr.seen": .string("252"), "herdr.space": .string("spae80a80b187091f89e82a46d84c31a27"), "where": .string("Dev / 1"),
        ])]))
        #expect(s.groups.done.isEmpty)
        #expect(s.groups.idle.map(\.address) == ["t16"])
    }

    @Test func groupsAreAPureFunctionOfTerminals() throws {
        let s = try snapshotStore()
        #expect(AgentGroups.make(from: s.terminals) == s.groups)
    }

    @Test func groupsSortNewestFirst() throws {
        let s = HerdrStore()
        func agent(_ a: String, _ ms: Int64) -> JSONValue {
            .object(["address": .string(a), "state": .string("live"), "labels": .object([:]), "status_ms": .int(ms), "status": status("working")])
        }
        s.applySnapshot(seq: 1, terminals: [agent("t1", 10), agent("t2", 30), agent("t3", 20)])
        #expect(s.groups.working.map(\.address) == ["t2", "t3", "t1"])
    }

    @Test func undecodablePatchKeepsPreviousTerminal() throws {
        let s = try snapshotStore()
        s.apply(HerdrEvent(type: "turn", terminal: "t16", seq: 101, data: ["turn": .string("x")]))
        #expect(s.terminal("t16")?.turn == 251)
        #expect(s.terminal("t16")?.status?.phase == .done)
        #expect(s.agents.map(\.address) == ["t16"])
    }
}
