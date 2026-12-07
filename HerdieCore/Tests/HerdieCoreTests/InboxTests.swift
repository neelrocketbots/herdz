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
        #expect(s.needsYou == [InboxRow(id: "t1", spaceKey: "spA", spaceName: "alpha", ordinal: 1, title: "Fix login", isWorking: false, statusMs: 100)])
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
}
