import Testing
@testable import HerdieCore

private typealias T = TestTerminals

struct AgentNamingTests {
    @Test func aTitledAgentIsNamedByItsSessionWithThePlaceBelow() throws {
        let s = Inbox.sections(terminals: [T.agent("t1", "blocked", title: "Fix login", where: "alpha / 1", ms: 100),
                                           T.agent("t3", "done", msg: "Opened PR #12", turn: 5, seen: 4, where: "alpha / review", ms: 300)],
                               layout: try T.layout())
        let titled = try #require(s.row(id: "t1"))
        #expect(titled.name == "Fix login")
        #expect(titled.detail == "alpha · 1")
        #expect(titled.place == "alpha · 1")
        // No session title: the place is the name and the status message the detail.
        let untitled = try #require(s.row(id: "t3"))
        #expect(untitled.name == "alpha · 2")
        #expect(untitled.detail == "Opened PR #12")
    }

    @Test func aLoneAgentsPlaceIsItsSpace() throws {
        let s = Inbox.sections(terminals: [T.agent("t4", "done", title: "Ship it", turn: 7, seen: 7, ms: 50)], layout: try T.layout())
        let row = try #require(s.row(id: "t4"))
        #expect(row.place == "Mobile")
        #expect(row.name == "Ship it")
    }

    @Test func placesAreSpokenWithoutPunctuation() {
        #expect(AgentNaming.spoken("Fix login, alpha · 2") == "Fix login, alpha, 2")
        #expect(AgentNaming.place(space: "alpha", ordinal: 2) == "alpha · 2")
        #expect(AgentNaming.place(space: "alpha", ordinal: nil) == "alpha")
    }

    @Test func placesMatchTheInbox() throws {
        let ts = [T.agent("t1", "blocked", title: "Fix login", where: "alpha / 1", ms: 100),
                  T.agent("t3", "done", msg: "Opened PR #12", turn: 5, seen: 4, where: "alpha / review", ms: 300)]
        let places = AgentNaming.places(terminals: ts, layout: try T.layout())
        #expect(places["t3"] == AgentPlace(spaceKey: "spA", spaceName: "alpha", ordinal: 2))
    }
}
