import Testing
@testable import HerdieCore

private typealias T = TestTerminals

private func terminals() -> [Terminal] {
    [
        T.agent("t1", "blocked", title: "Fix login", where: "alpha / 1", ms: 100),
        T.shell("t2", where: "alpha / 1"),
        T.agent("t3", "done", msg: "Opened PR #12", turn: 5, seen: 4, where: "alpha / review", ms: 300),
        T.agent("t4", "done", title: "Ship it", turn: 7, seen: 7, ms: 50),
        T.agent("t5", "idle", title: "Notes", where: "solo / 1", ms: 10),
    ]
}

struct InboxTests {
    @Test func rowsCarrySpaceTitleOrdinalAndSection() throws {
        let s = Inbox.sections(terminals: terminals(), layout: try T.layout())
        #expect(s.needsYou == [InboxRow(id: "t1", spaceKey: "spA", spaceName: "alpha", ordinal: 1, title: "Fix login", isWorking: false, statusMs: 100, isSessionTitle: true)])
        #expect(s.working.isEmpty)
        // Done only while unseen; the title falls back to the status message.
        #expect(s.done == [InboxRow(id: "t3", spaceKey: "spA", spaceName: "alpha", ordinal: 2, title: "Opened PR #12", isWorking: false, statusMs: 300)])
        #expect(s.idle.map(\.id) == ["t4", "t5"])
        #expect(s.idle[0].spaceName == "Mobile")
        #expect(s.idle[0].spaceKey == "spB")
        #expect(s.idle[0].ordinal == nil)              // the only agent in its space
        #expect(s.idle[1].spaceName == "solo")         // not in the layout: the where prefix
        #expect(s.idle[1].spaceKey == "solo")
        #expect(!s.isEmpty)
    }

    @Test func workingRowsSpin() throws {
        let s = Inbox.sections(terminals: [T.agent("t4", "working", title: "Tests")], layout: try T.layout())
        #expect(s.working.map(\.id) == ["t4"])
        #expect(s.working[0].isWorking)
    }

    @Test func searchMatchesSpaceNameOrTitle() throws {
        let l = try T.layout()
        let byName = Inbox.sections(terminals: terminals(), layout: l, query: "mobile")
        #expect(byName.idle.map(\.id) == ["t4"])
        #expect(byName.needsYou.isEmpty && byName.done.isEmpty)
        #expect(Inbox.sections(terminals: terminals(), layout: l, query: "LOGIN").needsYou.map(\.id) == ["t1"])
        let alpha = Inbox.sections(terminals: terminals(), layout: l, query: " alpha ")
        #expect(alpha.needsYou.map(\.id) == ["t1"] && alpha.done.map(\.id) == ["t3"] && alpha.idle.isEmpty)
        #expect(Inbox.sections(terminals: terminals(), layout: l, query: "   ") == Inbox.sections(terminals: terminals(), layout: l))
        #expect(Inbox.sections(terminals: terminals(), layout: l, query: "zzz").isEmpty)
    }

    @Test func searchIgnoresAccents() throws {
        let s = Inbox.sections(terminals: [T.agent("t9", "idle", title: "Café menu")], layout: try T.layout(), query: "cafe")
        #expect(s.idle.map(\.id) == ["t9"])
    }

    @Test func idleShowsThreeThenMore() {
        let rows = (1...5).map { InboxRow(id: "t\($0)", spaceKey: "k", spaceName: "n", ordinal: nil, title: "", isWorking: false, statusMs: nil) }
        let collapsed = Inbox.idleRows(rows, expanded: false, searching: false)
        #expect(collapsed.shown.map(\.id) == ["t1", "t2", "t3"])
        #expect(collapsed.hidden == 2)
        #expect(Inbox.idleRows(rows, expanded: true, searching: false).hidden == 0)
        #expect(Inbox.idleRows(rows, expanded: false, searching: true).shown.count == 5)
        #expect(Inbox.idleRows(Array(rows.prefix(3)), expanded: false, searching: false).hidden == 0)
    }

    @Test func noTerminalsIsEmpty() throws {
        let s = Inbox.sections(terminals: [], layout: try T.layout())
        #expect(s.isEmpty)
    }

    @Test func allSeenDoneAgentsAreIdle() throws {
        let s = Inbox.sections(terminals: [T.agent("t1", "done", turn: 3, seen: 3), T.agent("t2", "done", turn: 3, seen: 5)], layout: try T.layout())
        #expect(s.done.isEmpty)
        #expect(Set(s.idle.map(\.id)) == ["t1", "t2"])
    }

    @Test func unknownStateIsIdle() throws {
        let s = Inbox.sections(terminals: [T.agent("t1", "weird")], layout: try T.layout())
        #expect(s.idle.map(\.id) == ["t1"])
        #expect(s.needsYou.isEmpty && s.working.isEmpty && s.done.isEmpty)
    }

    @Test func errorFollowsTheDoneRule() throws {
        let s = Inbox.sections(terminals: [T.agent("t1", "error", turn: 5, seen: 4), T.agent("t2", "error", turn: 5, seen: 5)], layout: try T.layout())
        #expect(s.done.map(\.id) == ["t1"])
        #expect(s.idle.map(\.id) == ["t2"])
    }

    @Test func sectionsOrderNewestFirst() throws {
        let s = Inbox.sections(terminals: [T.agent("t1", "blocked", ms: 100), T.agent("t2", "blocked", ms: 300), T.agent("t3", "blocked", ms: 200)], layout: try T.layout())
        #expect(s.needsYou.map(\.id) == ["t2", "t3", "t1"])
    }

    @Test func idleRowsAtTheEdges() {
        func rows(_ n: Int) -> [InboxRow] {
            (0..<n).map { InboxRow(id: "t\($0)", spaceKey: "k", spaceName: "n", ordinal: nil, title: "", isWorking: false, statusMs: nil) }
        }
        let four = Inbox.idleRows(rows(4), expanded: false, searching: false)
        #expect(four.shown.count == 3 && four.hidden == 1)
        let none = Inbox.idleRows([], expanded: false, searching: false)
        #expect(none.shown.isEmpty && none.hidden == 0)
    }

    @Test func rootCwdGivesNoName() throws {
        // T.agent's cwd is "/", it is in no space and has no where label.
        let s = Inbox.sections(terminals: [T.agent("t99", "idle")], layout: try T.layout())
        #expect(s.idle[0].spaceName == "")
        #expect(Inbox.cwdName("") == "")
        #expect(Inbox.cwdName("/Users/x/proj") == "proj")
    }
}

private func titled(_ title: String, msg: String) throws -> Terminal {
    try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"title":"\#(title)","status":{"state":"working","app":"claude-code","msg":"\#(msg)"},"foreground":{"pid":1,"argv":["claude"]}}"#).decode(Terminal.self)
}

@Test func inputsIgnoreProgressMessagesOfTitledAgents() throws {
    let a = Inbox.inputs(terminals: [try titled("Fix bug", msg: "Reading a.swift")], layout: .empty)
    let b = Inbox.inputs(terminals: [try titled("Fix bug", msg: "Editing b.swift")], layout: .empty)
    #expect(a == b)
}

@Test func inputsKeepTheMessageWhenItIsTheRowTitle() throws {
    let a = Inbox.inputs(terminals: [try titled("", msg: "Reading a.swift")], layout: .empty)
    let b = Inbox.inputs(terminals: [try titled("", msg: "Editing b.swift")], layout: .empty)
    #expect(a != b)
    #expect(Inbox.sections(a).working.first?.title == "Reading a.swift")
}

@Test func aBlockedRowShowsWhatItAsksFor() throws {
    let blocked = TestTerminals.agent("t1", "blocked", title: "Fix login", msg: "approve Bash: rm -rf build")
    let s = Inbox.sections(Inbox.inputs(terminals: [blocked], layout: .empty))
    #expect(s.needsYou.first?.ask == "approve Bash: rm -rf build")
    #expect(s.needsYou.first?.name == "Fix login")          // still named by its session title
    // Without a message, nothing to ask.
    #expect(Inbox.sections(terminals: [TestTerminals.agent("t1", "blocked", title: "Fix login")], layout: .empty).needsYou.first?.ask == nil)
    // Only a blocked agent asks.
    #expect(Inbox.sections(terminals: [TestTerminals.agent("t1", "idle", msg: "approve Bash: x")], layout: .empty).idle.first?.ask == nil)
}

@Test func inputsKeepABlockedAgentsRequest() throws {
    let a = Inbox.inputs(terminals: [TestTerminals.agent("t1", "blocked", title: "Fix", msg: "approve Write: a")], layout: .empty)
    let b = Inbox.inputs(terminals: [TestTerminals.agent("t1", "blocked", title: "Fix", msg: "approve Write: b")], layout: .empty)
    #expect(a != b)
}

private func shellRunning(_ address: String, _ argv: [String], cwd: String, name: String? = nil, where w: String? = nil) throws -> Terminal {
    var o: [String: JSONValue] = [
        "address": .string(address), "state": .string("live"), "pid": .int(10), "cwd": .string(cwd),
        "argv": .array([.string("/bin/zsh"), .string("-l")]),
        "labels": .object(w.map { ["where": .string($0)] } ?? [:]),
        "foreground": .object(["pid": .int(11), "argv": .array(argv.map(JSONValue.string)), "name": .string("x"), "cwd": .string(cwd)]),
    ]
    if let name { o["name"] = .string(name) }
    return try JSONValue.object(o).decode(Terminal.self)
}

@Test func searchFindsShellsByProgramFolderOrName() throws {
    let all = [
        TestTerminals.agent("t1", "idle", title: "Notes", where: "alpha / 1"),
        try shellRunning("t2", ["npm", "run", "dev"], cwd: "/Users/me/web", where: "alpha / 1"),
        try shellRunning("t7", ["sleep", "9"], cwd: "/Users/me/api", name: "watcher"),
    ]
    let l = try TestTerminals.layout()
    // No query: shells stay out of the inbox.
    #expect(Inbox.sections(terminals: all, layout: l).terminals.isEmpty)
    let npm = Inbox.sections(terminals: all, layout: l, query: "npm")
    #expect(npm.terminals.map(\.id) == ["t2"])
    #expect(npm.terminals.first?.name == "npm run dev")
    #expect(npm.terminals.first?.detail == "alpha")
    #expect(npm.terminals.first?.isAgent == false)
    #expect(npm.terminals.first?.spaceName == "alpha")
    #expect(!npm.isEmpty)
    #expect(Inbox.sections(terminals: all, layout: l, query: "api").terminals.map(\.id) == ["t7"])        // folder
    #expect(Inbox.sections(terminals: all, layout: l, query: "watch").terminals.map(\.id) == ["t7"])      // name
    // The space name finds its agents and its shells.
    let alpha = Inbox.sections(terminals: all, layout: l, query: "alpha")
    #expect(alpha.idle.map(\.id) == ["t1"] && alpha.terminals.map(\.id) == ["t2"])
    // An agent by its folder.
    let agentIn = try JSONValue(parsing: #"{"address":"t9","state":"live","cwd":"/Users/me/herdie","status":{"app":"claude-code","state":"idle"},"foreground":{"pid":1,"argv":["claude"]}}"#).decode(Terminal.self)
    #expect(Inbox.sections(terminals: [agentIn], layout: .empty, query: "herdie").idle.map(\.id) == ["t9"])
}

@Test func needsYouCountsBlockedAgents() throws {
    let all = [
        TestTerminals.agent("t1", "blocked"), TestTerminals.agent("t2", "blocked"),
        TestTerminals.agent("t3", "working"), TestTerminals.shell("t4"),
    ]
    #expect(Inbox.needsYouCount(all) == 2)
    #expect(Inbox.needsYouCount([]) == 0)
}
