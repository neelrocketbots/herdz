import Foundation
import Testing
@testable import HerdieCore

private let web = "spae80a80b187091f89e82a46d84c31a27"
private let webTab = "tbbb3634f0e7d2fd23d151be36a818cb85"
private let mobile = "spac3a5675f0941cf903a33fbae7648ae6"
private func doc() throws -> JSONValue { try Fixture.json("herdr-app-doc.json") }
private func written(_ log: CallLog, _ i: Int = 0) throws -> HerdrLayout { try HerdrLayout(doc: log.params("doc.set")[i]["value"] ?? .null) }

/// doc.get answers the fixture (version 7, 8, …); doc.set fails `setFailures` times, then succeeds.
private func hc(_ log: CallLog, doc: JSONValue, setFailures: Int = 0, run: String = "t50") async -> HCClient {
    let gets = Counter(), sets = Counter()
    return await recordingClient(log) { method, params in
        switch method {
        case "machine.exec":
            // `test -d`: only "/nope" is missing.
            .ok(.object(["code": .int(params["argv"]?.arrayValue?.last == .string("/nope") ? 1 : 0), "stdout": .string(""), "stderr": .string(""), "timed_out": .bool(false)]))
        case "doc.get": .ok(.object(["value": doc, "version": .int(Int64(7 + gets.next()))]))
        case "doc.set": sets.next() < setFailures ? .fail("conflict") : .ok(.object(["version": .int(99)]))
        case "terminal.run": .ok(.object(["address": .string(run)]))
        case "terminal.kill": .ok(.object(["address": .string("x"), "state": .string("finished")]))
        case "terminal.rm": .ok(.object(["removed": .string("x")]))
        default: .fail("unknown_method")
        }
    }
}

/// Drops the block showing `terminal` (Herdr does this when a terminal finishes).
private func removingPane(_ doc: JSONValue, _ terminal: String) throws -> JSONValue {
    switch doc {
    case .object(var o):
        for (k, v) in o { o[k] = try removingPane(v, terminal) }
        return .object(o)
    case .array(let items):
        return .array(try items.filter { $0["content"]?["terminal"]?.stringValue != terminal }.map { try removingPane($0, terminal) })
    default: return doc
    }
}

private func rawSpace(_ doc: JSONValue, _ id: String) -> JSONValue? { doc["spaces"]?.arrayValue?.first { $0["id"]?.stringValue == id } }

struct HerdrDocEditTests {
    @Test func idsLookLikeHerdrs() {
        let id = HerdrIDs.make("sp")
        #expect(id.hasPrefix("sp"))
        #expect(id.count == 34)
        #expect(id.dropFirst(2).allSatisfy { "0123456789abcdef".contains($0) })
        #expect(HerdrIDs.make("p") != HerdrIDs.make("p"))
    }

    // Review Focus 3.
    @Test func addingSpaceKeepsEverythingElse() throws {
        let before = try JSONValue(parsing: #"{"extra":{"k":1},"spaces":[{"id":"sp1","name":"","folder":"/a","color":"x","tabs":[]}]}"#)
        let after = try HerdrDocEdit.addingSpace(before, spaceID: "sp2", folder: "/b", tabID: "tb2", paneID: "p2", terminal: "t2")
        #expect(after["extra"] == before["extra"])
        #expect(after["spaces"]?.arrayValue?.first == before["spaces"]?.arrayValue?.first)
        let layout = try HerdrLayout(doc: after)
        #expect(layout.spaces.map(\.id) == ["sp1", "sp2"])
        let added = try #require(layout.space(id: "sp2"))
        #expect(added.folder == "/b")
        #expect(added.tabs.map(\.id) == ["tb2"])
        #expect(added.tabs[0].root.panes == [PaneRef(paneID: "p2", terminal: "t2")])
    }

    @Test func addingSpaceToANeverWrittenDoc() throws {
        let after = try HerdrDocEdit.addingSpace(.null, spaceID: "sp2", folder: "/b", tabID: "tb2", paneID: "p2", terminal: "t2")
        #expect(try HerdrLayout(doc: after).spaces.map(\.id) == ["sp2"])
        #expect(throws: DocEditError.notAnObject) { try HerdrDocEdit.addingSpace(.array([]), spaceID: "s", folder: "/", tabID: "t", paneID: "p", terminal: "t1") }
    }

    @Test func addingTabAppendsToThatSpaceOnly() throws {
        let before = try doc()
        let beforeLayout = try HerdrLayout(doc: before)
        let after = try HerdrDocEdit.addingTab(before, spaceID: web, tabID: "tbNew", paneID: "pNew", terminal: "t9")
        let l = try HerdrLayout(doc: after)
        #expect(l.space(id: web)?.tabs.map(\.id) == [webTab, "tbNew"])
        #expect(l.space(id: web)?.tabs.last?.root.terminalIDs == ["t9"])
        #expect(l.space(id: mobile) == beforeLayout.space(id: mobile))
        #expect(rawSpace(after, mobile) == rawSpace(before, mobile))   // untouched space, raw JSON
        #expect(throws: DocEditError.spaceNotFound) { try HerdrDocEdit.addingTab(before, spaceID: "spNope", tabID: "t", paneID: "p", terminal: "t1") }
    }

    @Test func addingPaneAppendsToTheTabRoot() throws {
        let after = try HerdrDocEdit.addingPane(try doc(), spaceID: web, tabID: webTab, paneID: "pNew", terminal: "t9")
        #expect(try HerdrLayout(doc: after).space(id: web)?.tabs.first?.root.terminalIDs == ["t16", "t2v", "t9"])
        let before = try doc()
        #expect(rawSpace(after, mobile) == rawSpace(before, mobile))
        var rawRootBefore = try #require(rawSpace(before, web)?["tabs"]?.arrayValue?.first?["root"]?.objectValue)
        var rawRootAfter = try #require(rawSpace(after, web)?["tabs"]?.arrayValue?.first?["root"]?.objectValue)
        #expect(rawRootAfter["children"]?.arrayValue?.count == (rawRootBefore["children"]?.arrayValue?.count ?? 0) + 1)
        rawRootBefore["children"] = nil
        rawRootAfter["children"] = nil
        #expect(rawRootAfter == rawRootBefore)
        #expect(throws: DocEditError.tabNotFound) { try HerdrDocEdit.addingPane(try doc(), spaceID: web, tabID: "tbNope", paneID: "p", terminal: "t9") }
        let blockRoot = try JSONValue(parsing: #"{"spaces":[{"id":"sp1","tabs":[{"id":"tb1","root":{"id":"p1","type":"block","content":{"terminal":"t1"}}}]}]}"#)
        #expect(throws: DocEditError.unsupportedLayout) { try HerdrDocEdit.addingPane(blockRoot, spaceID: "sp1", tabID: "tb1", paneID: "p", terminal: "t9") }
    }

    @Test func replacingTerminalKeepsThePane() throws {
        let after = HerdrDocEdit.replacingTerminal(try doc(), old: "t2v", new: "t50")
        #expect(try HerdrLayout(doc: after).space(id: web)?.tabs.first?.root.panes == [
            PaneRef(paneID: "p9f52225a09d3054e82c4ddfa3d1b1a55", terminal: "t16"),
            PaneRef(paneID: "p77c8b581ee20abacca7ac2635952f284", terminal: "t50"),
        ])
        #expect(try HerdrLayout(doc: after).space(id: mobile)?.terminalIDs == ["t4q"])
        #expect(rawSpace(after, mobile) == rawSpace(try doc(), mobile))
    }

    @Test func aPanesSpotIsItsSplitAndPlace() throws {
        let spot = try #require(HerdrDocEdit.spot(of: "t2v", in: try doc()))
        #expect(spot.parentID == "s7bfdb03c47a3ce64bbf74db636bebc14")
        #expect(spot.index == 1)
        #expect(spot.size == .object(["weight": .double(0.5069664120674133)]))
        #expect(HerdrDocEdit.spot(of: "nope", in: try doc()) == nil)
    }

    @Test func placingPutsTheNewPaneBackInTheOldSpot() throws {
        let spot = try #require(HerdrDocEdit.spot(of: "t16", in: try doc()))
        // As Herdr leaves it: the old pane gone, the new one appended at the end of the tab.
        var after = try HerdrDocEdit.addingPane(try doc(), spaceID: web, tabID: webTab, paneID: "adopt:p:t60", terminal: "t60")
        after = try removingPane(after, "t16")
        #expect(try HerdrLayout(doc: after).space(id: web)?.tabs.first?.root.terminalIDs == ["t2v", "t60"])
        let placed = HerdrDocEdit.placing(after, terminal: "t60", at: spot)
        let root = try #require(try HerdrLayout(doc: placed).space(id: web)?.tabs.first?.root)
        #expect(root.terminalIDs == ["t60", "t2v"])
        if case .split(_, _, _, let children) = root { #expect(children.count == 1) }    // the appended pane is gone
        // Its old size comes with it.
        #expect(HerdrDocEdit.spot(of: "t60", in: placed)?.size == spot.size)
        // Other spaces are untouched.
        #expect(rawSpace(placed, mobile) == rawSpace(try doc(), mobile))
    }

    @Test func placingWithoutTheSplitOrThePaneChangesNothing() throws {
        let gone = HerdrDocEdit.PaneSpot(parentID: "sGone", index: 0, size: nil)
        let d = try HerdrDocEdit.addingPane(try doc(), spaceID: web, tabID: webTab, paneID: "p60", terminal: "t60")
        #expect(HerdrDocEdit.placing(d, terminal: "t60", at: gone) == d)
        let spot = try #require(HerdrDocEdit.spot(of: "t16", in: try doc()))
        #expect(HerdrDocEdit.placing(try doc(), terminal: "t99", at: spot) == (try doc()))
    }

    @Test func removingSpaceRemovesOnlyIt() throws {
        let after = try HerdrDocEdit.removingSpace(try doc(), spaceID: mobile)
        #expect(try HerdrLayout(doc: after).spaces.map(\.id) == [web])
    }
}

struct LayoutActionsTests {
    // Review Focus 3.
    @Test func updateRetriesOnVersionConflict() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc(), setFailures: 1)
        try await LayoutActions(client: client).update { try HerdrDocEdit.removingSpace($0, spaceID: mobile) }
        #expect(log.methods == ["doc.get", "doc.set", "doc.get", "doc.set"])
        #expect(log.params("doc.get") == [.object(["name": .string("herdr-app")]), .object(["name": .string("herdr-app")])])
        #expect(log.params("doc.set").map { $0["name"] } == [.string("herdr-app"), .string("herdr-app")])
        #expect(log.params("doc.set").map { $0["version"] } == [.int(7), .int(8)])
        #expect(try written(log, 1).spaces.map(\.id) == [web])
    }

    // Unknown keys survive a write: the written doc is the raw fixture minus only what the edit removed.
    @Test func unknownKeysSurviveAWrite() async throws {
        let raw = try doc()
        let log = CallLog()
        let client = await hc(log, doc: raw)
        try await LayoutActions(client: client).update { try HerdrDocEdit.removingSpace($0, spaceID: mobile) }
        var expected = try #require(raw.objectValue)
        expected["spaces"] = .array((raw["spaces"]?.arrayValue ?? []).filter { $0["id"]?.stringValue != mobile })
        #expect(log.params("doc.set").first?["value"] == .object(expected))
    }

    @Test func unchangedEditWritesNothing() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        try await LayoutActions(client: client).update { $0 }
        #expect(log.methods == ["doc.get"])
    }

    @Test func unclearWriteFailureKeepsThePaneThatMadeItIn() async throws {
        let log = CallLog()
        let reads = Counter()
        let base = try doc()
        let landed = try HerdrDocEdit.addingPane(base, spaceID: web, tabID: webTab, paneID: "pX", terminal: "t50")
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "doc.get": .ok(.object(["value": reads.next() == 0 ? base : landed, "version": .int(7)]))   // the re-read sees it
            case "doc.set": .failNoKind
            case "terminal.run": .ok(.object(["address": .string("t50")]))
            default: .fail("unknown_method")
            }
        }
        let address = try await LayoutActions(client: client).newTerminal(NewTerminal(cwd: "/x", spaceID: web, tabID: webTab), recipe: .doc)
        #expect(address == "t50")
        #expect(log.methods == ["terminal.run", "doc.get", "doc.set", "doc.get"])
    }

    @Test func unclearWriteFailureCleansUpWhenThePaneIsNotThere() async throws {
        let log = CallLog()
        let base = try doc()
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "doc.get": return .ok(.object(["value": base, "version": .int(7)]))
            case "doc.set": return .failNoKind
            case "terminal.run": return .ok(.object(["address": .string("t50")]))
            default: return .ok(.object(["address": .string("t50"), "state": .string("finished")]))
            }
        }
        await #expect(throws: (any Error).self) {
            try await LayoutActions(client: client).newTerminal(NewTerminal(cwd: "/x", spaceID: web, tabID: webTab), recipe: .doc)
        }
        #expect(log.params("terminal.kill") == [.object(["terminal": .string("t50")])])
        #expect(log.params("terminal.rm") == [.object(["terminal": .string("t50")])])
    }

    @Test func updateGivesUpAfterThreeConflicts() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc(), setFailures: 5)
        await #expect(throws: ActionError.other(LayoutActions.conflictMessage)) {
            try await LayoutActions(client: client).update { try HerdrDocEdit.addingSpace($0, spaceID: "sp9", folder: "/z", tabID: "tb9", paneID: "p9", terminal: "t9") }
        }
        #expect(log.params("doc.set").count == 3)
    }

    @Test func otherWriteFailuresAreNotRetried() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in
            method == "doc.get" ? .ok(.object(["value": .null, "version": .int(1)])) : .fail("unavailable")
        }
        await #expect(throws: ActionError.unavailable) { try await LayoutActions(client: client).update { try HerdrDocEdit.addingSpace($0, spaceID: "sp9", folder: "/z", tabID: "tb9", paneID: "p9", terminal: "t9") } }
        #expect(log.params("doc.set").count == 1)
    }

    @Test func goneSpaceIsReadableCopy() async throws {
        let client = await hc(CallLog(), doc: try doc())
        await #expect(throws: ActionError.other("That space or tab is no longer on your Mac.")) {
            try await LayoutActions(client: client).update { try HerdrDocEdit.addingTab($0, spaceID: "spGone", tabID: "t", paneID: "p", terminal: "t1") }
        }
    }

    @Test func createSpaceWithDocRecipeRunsThenWrites() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        let id = try await LayoutActions(client: client).createSpace(folder: "/x/new", recipe: .doc)
        #expect(log.methods == ["machine.exec", "terminal.run", "doc.get", "doc.set"])
        let run = try #require(log.params("terminal.run").first)
        #expect(run["labels"]?["herdr.space"]?.stringValue == id)
        #expect(run["cwd"] == .string("/x/new"))
        let space = try #require(try written(log).space(id: id))
        #expect(space.folder == "/x/new")
        #expect(space.terminalIDs == ["t50"])
        #expect(space.tabs.first?.id == run["labels"]?["herdr.tab"]?.stringValue)
    }

    @Test func createSpaceWithLabelsRecipeOnlyRuns() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        try await LayoutActions(client: client).createSpace(folder: "/x/new", recipe: .labels)
        #expect(log.methods == ["machine.exec", "terminal.run"])
        #expect(log.params("machine.exec").first?["argv"] == .array([.string("test"), .string("-d"), .string("/x/new")]))
    }

    @Test func createSpaceRefusesAMissingFolder() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        await #expect(throws: NewSpaceError.noFolder("/nope")) {
            try await LayoutActions(client: client).createSpace(folder: "/nope", recipe: .labels)
        }
        #expect(log.methods == ["machine.exec"])   // no shell started
        #expect(NewSpaceError.noFolder("/nope").message == "There's no folder at /nope on your Mac.")
    }

    @Test func createSpaceCleansUpItsShellWhenTheWriteFails() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc(), setFailures: 5)
        await #expect(throws: (any Error).self) { try await LayoutActions(client: client).createSpace(folder: "/x/new", recipe: .doc) }
        #expect(Array(log.methods.suffix(2)) == ["terminal.kill", "terminal.rm"])
        #expect(log.params("terminal.kill") == [.object(["terminal": .string("t50")])])
        #expect(log.params("terminal.rm") == [.object(["terminal": .string("t50")])])
    }

    @Test func unsupportedRecipeDoesNothing() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        await #expect(throws: ActionError.other(LayoutActions.unsupportedMessage)) {
            try await LayoutActions(client: client).createTab(spaceID: web, folder: "/x", recipe: .unsupported)
        }
        #expect(log.methods.isEmpty)
    }

    @Test func createTabReturnsTheNewTabID() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        let tab = try await LayoutActions(client: client).createTab(spaceID: web, folder: "/x", recipe: .doc)
        #expect(try written(log).space(id: web)?.tabs.last?.id == tab)
        #expect(log.params("terminal.run").first?["labels"]?["herdr.tab"]?.stringValue == tab)
    }

    @Test func newTerminalWithDocRecipeAddsAPane() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc())
        let address = try await LayoutActions(client: client).newTerminal(NewTerminal(cwd: "/x", spaceID: web, tabID: webTab), recipe: .doc)
        #expect(address == "t50")
        #expect(try written(log).space(id: web)?.tabs.first?.root.terminalIDs == ["t16", "t2v", "t50"])
    }

    @Test func restartWithDocRecipeSwapsThePaneBeforeRemovingTheOld() async throws {
        let log = CallLog()
        let client = await hc(log, doc: try doc(), run: "t60")
        let old = try Fixture.json("terminal-shell.json").decode(Terminal.self)   // t2v
        #expect(try await LayoutActions(client: client).restart(old, recipe: .doc) == "t60")
        #expect(log.methods == ["terminal.kill", "terminal.run", "doc.get", "doc.set", "terminal.rm"])
        #expect(try written(log).space(id: web)?.tabs.first?.root.terminalIDs == ["t16", "t60"])
        #expect(log.params("terminal.kill") == [.object(["terminal": .string("t2v")])])
        #expect(log.params("terminal.rm") == [.object(["terminal": .string("t2v")])])
        #expect(log.params("terminal.run").first?["argv"] == .array(old.argv.map(JSONValue.string)))
    }

    @Test func restartWithLabelsRecipePutsTheNewPaneWhereTheOldOneWas() async throws {
        let log = CallLog()
        let original = try doc()
        // What Herdr does: the finished pane goes, the new terminal is appended to the tab.
        let herdr = try removingPane(try HerdrDocEdit.addingPane(original, spaceID: web, tabID: webTab, paneID: "adopt:p:t60", terminal: "t60"), "t16")
        let runs = Counter()
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "doc.get": .ok(.object(["value": runs.peek() > 0 ? herdr : original, "version": .int(7)]))
            case "doc.set": .ok(.object(["version": .int(8)]))
            case "terminal.run": { _ = runs.next(); return .ok(.object(["address": .string("t60")])) }()
            case "terminal.kill": .ok(.object(["address": .string("t16"), "state": .string("finished")]))
            case "terminal.rm": .ok(.object(["removed": .string("t16")]))
            default: .fail("unknown_method")
            }
        }
        let old = try Fixture.json("terminal-claude.json").decode(Terminal.self)   // t16, first in its column
        #expect(try await LayoutActions(client: client).restart(old, recipe: .labels) == "t60")
        #expect(log.methods == ["doc.get", "terminal.kill", "terminal.run", "doc.get", "doc.get", "doc.set", "terminal.rm"])
        #expect(try written(log).space(id: web)?.tabs.first?.root.terminalIDs == ["t60", "t2v"])
    }

    @Test func restartWithLabelsRecipeStillWorksWhenTheDocCantBeRead() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "terminal.run": .ok(.object(["address": .string("t60")]))
            case "terminal.kill": .ok(.object(["address": .string("t16"), "state": .string("finished")]))
            case "terminal.rm": .ok(.object(["removed": .string("t16")]))
            default: .fail("unknown_method")
            }
        }
        let old = try Fixture.json("terminal-claude.json").decode(Terminal.self)
        #expect(try await LayoutActions(client: client).restart(old, recipe: .labels) == "t60")
        #expect(log.methods == ["doc.get", "terminal.kill", "terminal.run", "terminal.rm"])
    }

    @Test func folderExistsUsesTestD() async throws {
        let log = CallLog()
        let codes = Counter()
        let client = await recordingClient(log) { _, _ in
            .ok(.object(["code": .int(codes.next() == 0 ? 0 : 1), "stdout": .string(""), "stderr": .string(""), "timed_out": .bool(false)]))
        }
        let actions = LayoutActions(client: client)
        #expect(try await actions.folderExists("/x"))
        #expect(try await actions.folderExists("/nope") == false)
        #expect(log.params("machine.exec").first?["argv"] == .array([.string("test"), .string("-d"), .string("/x")]))
    }
}
