import Testing
@testable import HerdzCore

private func pane(_ id: String, _ t: String, _ w: Double = 1) -> PaneNode { .pane(id: id, terminal: t, weight: w) }

struct PaneGeometryTests {
    @Test func singlePaneFillsTheTab() {
        #expect(PaneGeometry.rects(pane("a", "t1")) == [PaneRect(paneID: "a", terminal: "t1", x: 0, y: 0, width: 1, height: 1)])
    }

    @Test func rowSplitsLeftToRightByWeight() {
        let node = PaneNode.split(id: "s", axis: .row, weight: 1, children: [pane("a", "t1", 1), pane("b", "t2", 3)])
        #expect(PaneGeometry.rects(node) == [
            PaneRect(paneID: "a", terminal: "t1", x: 0, y: 0, width: 0.25, height: 1),
            PaneRect(paneID: "b", terminal: "t2", x: 0.25, y: 0, width: 0.75, height: 1),
        ])
    }

    @Test func columnInsideRowStacksTopToBottom() {
        let node = PaneNode.split(id: "s", axis: .row, weight: 1, children: [
            pane("a", "t1"),
            .split(id: "c", axis: .column, weight: 1, children: [pane("b", "t2"), pane("c", "t3")]),
        ])
        #expect(PaneGeometry.rects(node) == [
            PaneRect(paneID: "a", terminal: "t1", x: 0, y: 0, width: 0.5, height: 1),
            PaneRect(paneID: "b", terminal: "t2", x: 0.5, y: 0, width: 0.5, height: 0.5),
            PaneRect(paneID: "c", terminal: "t3", x: 0.5, y: 0.5, width: 0.5, height: 0.5),
        ])
    }

    @Test func badWeightsCountAsOne() {
        let node = PaneNode.split(id: "s", axis: .row, weight: 1, children: [pane("a", "t1", 0), pane("b", "t2", -2), pane("c", "t3", .nan)])
        let widths = PaneGeometry.rects(node).map(\.width)
        #expect(widths.count == 3)
        #expect(widths.allSatisfy { abs($0 - 1.0 / 3) < 1e-9 })
    }

    @Test func emptySplitHasNoPanes() {
        #expect(PaneGeometry.rects(.split(id: "s", axis: .row, weight: 1, children: [])).isEmpty)
    }

    @Test func realTabMatchesTheMacSplit() throws {
        let tab = try #require(try HerdrLayout(doc: Fixture.json("herdr-app-doc.json")).spaces.first?.tabs.first)
        let r = PaneGeometry.rects(tab.root)
        #expect(r.map(\.terminal) == ["t16", "t2v"])
        #expect(abs(r[0].height - 0.7465) < 0.001)
        #expect(abs(r[1].y - 0.7465) < 0.001)
        #expect(r[0].width == 1)
    }

    @Test func spacesListShowsTabsAndWork() throws {
        let terminals = [
            TestTerminals.agent("t1", "working", where: "alpha / 1"),
            TestTerminals.shell("t2"),
            TestTerminals.agent("t3", "idle"),
            TestTerminals.agent("t4", "done"),
        ]
        let rows = SpacesList.rows(layout: try TestTerminals.layout(), terminals: terminals)
        #expect(rows.map(\.id) == ["spA", "spB"])
        #expect(rows.map(\.name) == ["alpha", "Mobile"])
        #expect(rows.map(\.folder) == ["/Users/me/Dev/alpha", "/Users/me/Dev/beta"])
        #expect(rows.map(\.isWorking) == [true, false])
        #expect(rows[0].tabs.map(\.title) == ["Claude", "review"])   // unnamed: its first pane
        #expect(rows[0].tabs.map(\.isWorking) == [true, false])
        #expect(rows[0].tabs[0].rects.map(\.terminal) == ["t1", "t2"])
    }

    @Test func spacesSearchMatchesNameFolderAndTabTitles() throws {
        let rows = SpacesList.rows(layout: try TestTerminals.layout(), terminals: [TestTerminals.shell("t2")])
        #expect(SpacesList.filter(rows, query: "").map(\.id) == ["spA", "spB"])
        #expect(SpacesList.filter(rows, query: "  ALPHA ").map(\.id) == ["spA"])
        #expect(SpacesList.filter(rows, query: "beta").map(\.id) == ["spB"])      // folder
        #expect(SpacesList.filter(rows, query: "review").map(\.id) == ["spA"])    // a tab's title
        #expect(SpacesList.filter(rows, query: "nothing").isEmpty)
    }

    @Test func aSpaceWithABlockedAgentNeedsYou() throws {
        let rows = SpacesList.rows(layout: try TestTerminals.layout(), terminals: [
            TestTerminals.agent("t3", "blocked"),
            TestTerminals.agent("t4", "working"),
        ])
        #expect(rows.map(\.needsYou) == [true, false])
        #expect(rows.map(\.isWorking) == [false, true])
    }

    @Test func spacesWithOneNameShowWhereTheyAre() throws {
        let doc = try JSONValue(parsing: #"""
        {"spaces":[
         {"id":"s1","name":"","folder":"/Users/me/Dev/web","tabs":[]},
         {"id":"s2","name":"","folder":"/Users/me/Work/web","tabs":[]},
         {"id":"s3","name":"","folder":"/Users/me/Dev/api","tabs":[]},
         {"id":"s4","name":"","folder":"/a/x/y/api","tabs":[]}
        ]}
        """#)
        let rows = SpacesList.rows(layout: try HerdrLayout(doc: doc), terminals: [])
        #expect(rows.map(\.name) == ["web", "web", "api", "api"])
        #expect(rows.map(\.detail) == ["Dev/web", "Work/web", "Dev/api", "y/api"])
        #expect(SpacesList.distinguishing(["/a/b/c", "/z/b/c"]) == ["a/b/c", "z/b/c"])
        // Nothing tells the same folder apart; a lone name needs nothing.
        #expect(SpacesList.distinguishing(["/a/web", "/a/web"]) == [nil, nil])
        #expect(SpacesList.distinguishing(["/a/web"]) == [nil])
    }
}
