import Testing
@testable import HerdieCore

private func layout() throws -> HerdrLayout { try HerdrLayout(doc: Fixture.json("herdr-app-doc.json")) }
private func terminal(_ json: String) throws -> Terminal { try JSONValue(parsing: json).decode(Terminal.self) }
private let webSpace = "spae80a80b187091f89e82a46d84c31a27"
private let mobileSpace = "spac3a5675f0941cf903a33fbae7648ae6"

struct LayoutIndexTests {
    @Test func panesAreInLayoutOrder() throws {
        let tab = try #require(try layout().spaces.first?.tabs.first)
        #expect(tab.root.panes == [
            PaneRef(paneID: "p9f52225a09d3054e82c4ddfa3d1b1a55", terminal: "t16"),
            PaneRef(paneID: "p77c8b581ee20abacca7ac2635952f284", terminal: "t2v"),
        ])
        #expect(try layout().spaces.first?.terminalIDs == ["t16", "t2v"])
    }

    @Test func locationPrefersThePaneTree() throws {
        let t = try terminal(#"{"address":"t16","labels":{"herdr.space":"spWrong","herdr.tab":"tbWrong"}}"#)
        #expect(try layout().location(of: t) == TerminalLocation(spaceID: webSpace, tabID: "tbbb3634f0e7d2fd23d151be36a818cb85"))
    }

    @Test func locationFallsBackToLabelsOfAKnownSpace() throws {
        let t = try terminal(#"{"address":"t99","labels":{"herdr.space":"spac3a5675f0941cf903a33fbae7648ae6","herdr.tab":"tbX"}}"#)
        #expect(try layout().location(of: t) == TerminalLocation(spaceID: mobileSpace, tabID: "tbX"))
        let lost = try terminal(#"{"address":"t98","labels":{"herdr.space":"spGone"}}"#)
        #expect(try layout().location(of: lost) == nil)
        #expect(try layout().location(of: terminal(#"{"address":"t97"}"#)) == nil)
    }

    @Test func wherePrefixIsTheDesktopSpaceName() {
        #expect(SpaceNames.wherePrefix("Dev / 1") == "Dev")
        #expect(SpaceNames.wherePrefix("herdie / tab 2") == "herdie")
        #expect(SpaceNames.wherePrefix("voice-routing / 2") == "voice-routing")
        #expect(SpaceNames.wherePrefix("solo") == nil)
        #expect(SpaceNames.wherePrefix(" / 1") == nil)
        #expect(SpaceNames.wherePrefix(nil) == nil)
    }

    @Test func spaceNameIsOwnNameThenWhereThenFolder() throws {
        let l = try layout()
        let web = try #require(l.space(id: webSpace))
        let mobile = try #require(l.space(id: mobileSpace))
        let t16 = try Fixture.json("terminal-claude.json").decode(Terminal.self)   // where "Dev / 1"
        #expect(SpaceNames.name(of: mobile, terminals: [t16]) == "Mobile")
        #expect(SpaceNames.name(of: web, terminals: [t16]) == "Dev")
        #expect(SpaceNames.name(of: web, terminals: []) == "acme-web")
    }

    @Test func tabTitleIsNameOrPosition() throws {
        let tab = try #require(try layout().spaces.first?.tabs.first)   // name ""
        #expect(tab.title(at: 0) == "1")
        #expect(tab.title(at: 2) == "3")
        var named = tab
        named.name = "review"
        #expect(named.title(at: 0) == "review")
    }

    @Test func anUnnamedTabIsCalledByItsFirstPane() throws {
        let tab = try #require(try layout().spaces.first?.tabs.first)   // name ""
        let first = try #require(tab.root.terminalIDs.first)
        #expect(tab.title(at: 0, terminals: [TestTerminals.agent(first, "idle", title: "Reply box polish")]) == "Reply box polish")
        #expect(tab.title(at: 1, terminals: []) == "2")                // nothing known: its position
        var named = tab
        named.name = "review"
        #expect(named.title(at: 0, terminals: [TestTerminals.agent(first, "idle", title: "x")]) == "review")
    }

    // Review Focus 1.
    @Test func tabTerminalsSkipUnknownOnes() throws {
        let tab = try #require(try layout().spaces.first?.tabs.first)   // t16, t2v
        let shell = try Fixture.json("terminal-shell.json").decode(Terminal.self)
        #expect(tab.terminals(in: [shell]).map(\.address) == ["t2v"])
        #expect(tab.terminals(in: []).isEmpty)
    }
}

struct LayoutLossyTests {
    @Test func aMalformedSpaceOrTabIsSkipped() throws {
        let doc = try JSONValue(parsing: #"""
        {"spaces":[
          {"name":"no id"},
          "junk",
          {"id":"sp1","folder":"/a","tabs":[
            {"id":"tbBad"},
            7,
            {"id":"tb1","root":{"id":"r","type":"row","children":[{"id":"p1","type":"block","content":{"terminal":"t1"}}]}}
          ]}
        ]}
        """#)
        let layout = try HerdrLayout(doc: doc)
        #expect(layout.spaces.map(\.id) == ["sp1"])
        #expect(layout.spaces.first?.tabs.map(\.id) == ["tb1"])
        #expect(layout.spaces.first?.terminalIDs == ["t1"])
    }

    @Test func nilTerminalLeafAndDuplicateAddressesDoNotCrash() throws {
        let doc = try JSONValue(parsing: #"""
        {"spaces":[{"id":"sp1","tabs":[{"id":"tb1","root":{"id":"r","type":"row","size":{"weight":3},"children":[
          {"id":"p1","type":"block","size":{"weight":2},"content":{"terminal":"t1"}},
          {"id":"p2","type":"block"},
          {"id":"p3","type":"block","content":{"terminal":"t1"}}
        ]}}]}]}
        """#)
        let layout = try HerdrLayout(doc: doc)
        let root = try #require(layout.spaces.first?.tabs.first?.root)
        #expect(root.weight == 3)
        #expect(root.panes.map(\.paneID) == ["p1", "p3"])
        #expect(root.terminalIDs == ["t1", "t1"])
        guard case .split(_, _, _, let children) = root else { Issue.record("not a split"); return }
        #expect(children.map(\.weight) == [2, 1, 1])
        let shell = try Fixture.json("terminal-shell.json").decode(Terminal.self)
        #expect(layout.spaces.first?.tabs.first?.terminals(in: [shell, shell]).isEmpty == true)
        #expect(layout.space(id: "sp1")?.terminalIDs == ["t1", "t1"])
    }
}
