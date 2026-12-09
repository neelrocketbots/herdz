import Foundation
import Testing
@testable import HerdieCore

private func terminal(_ json: String) throws -> Terminal { try JSONValue(parsing: json).decode(Terminal.self) }
private let finished: JSONValue = .object(["address": .string("t5"), "state": .string("finished")])

struct TerminalCallsTests {
    @Test func readAsksForHistoryLines() {
        #expect(TerminalCalls.read("t9") == RPCCall("terminal.read", ["terminal": .string("t9"), "lines": .int(0)]))
        #expect(TerminalCalls.read("t9", history: 200).params["lines"] == .int(200))
        #expect(TerminalCalls.read("t9", history: -5).params["lines"] == .int(0))
    }

    @Test func keysByNameAcceptAnyHcKey() {
        #expect(TerminalCalls.keys("t9", names: ["ctrl+u", "ctrl+enter"]) == RPCCall("terminal.keys", [
            "terminal": .string("t9"), "keys": .array([.string("ctrl+u"), .string("ctrl+enter")]),
        ]))
    }

    @Test func putCarriesNameAndBase64() {
        #expect(TerminalCalls.put("t9", name: "a b.png", data: Data([1, 2, 3])) == RPCCall("terminal.put", [
            "terminal": .string("t9"), "name": .string("a b.png"), "data": .string("AQID"),
        ]))
    }

    @Test func sendInterruptKillRemove() {
        #expect(TerminalCalls.send("t9", text: "ls -la") == RPCCall("terminal.send", ["terminal": .string("t9"), "text": .string("ls -la")]))
        #expect(TerminalCalls.interrupt("t9") == RPCCall("terminal.interrupt", ["terminal": .string("t9")]))
        #expect(TerminalCalls.kill("t9") == RPCCall("terminal.kill", ["terminal": .string("t9")]))
        #expect(TerminalCalls.remove("t9") == RPCCall("terminal.rm", ["terminal": .string("t9")]))
    }

    @Test func markSeenWritesTheCurrentTurn() throws {
        let behind = try terminal(#"{"address":"t1","turn":7,"labels":{"herdr.seen":"5"}}"#)
        #expect(TerminalCalls.markSeen(behind) == RPCCall("terminal.label", [
            "terminal": .string("t1"), "labels": .object(["herdr.seen": .string("7")]),
        ]))
        #expect(TerminalCalls.markSeen(try terminal(#"{"address":"t1","turn":7,"labels":{}}"#)) != nil)
    }

    // Review Focus 5.
    @Test func markSeenNeverLowers() throws {
        #expect(TerminalCalls.markSeen(try terminal(#"{"address":"t1","turn":7,"labels":{"herdr.seen":"7"}}"#)) == nil)
        #expect(TerminalCalls.markSeen(try terminal(#"{"address":"t1","turn":7,"labels":{"herdr.seen":"9"}}"#)) == nil)
    }

    @Test func newTerminalIsTheMacShellLabelledIntoTheTab() {
        #expect(TerminalCalls.run(NewTerminal(cwd: "/x", spaceID: "spA", tabID: "tbA")) == RPCCall("terminal.run", [
            "cwd": .string("/x"),
            "labels": .object(["herdr.space": .string("spA"), "herdr.tab": .string("tbA")]),
            "no_parent": .bool(true),
        ]))
    }

    @Test func restartKeepsArgvCwdLabelsAndName() throws {
        let t = try terminal(#"{"address":"t5","argv":["npm","run","dev"],"cwd":"/x","name":"web","labels":{"herdr.space":"spA","herdr.tab":"tbA","herdr.seen":"4","where":"alpha / 1","herdr.right-click":"program","mine":"1"}}"#)
        #expect(TerminalCalls.restart(t) == RPCCall("terminal.run", [
            "argv": .array([.string("npm"), .string("run"), .string("dev")]),
            "cwd": .string("/x"),
            "labels": .object(["herdr.space": .string("spA"), "herdr.tab": .string("tbA"), "herdr.right-click": .string("program"), "mine": .string("1")]),
            "name": .string("web"),
            "no_parent": .bool(true),
        ]))
    }

    @Test func errorsInTerminalWords() {
        #expect(ActionError.notFound.terminalMessage == "This terminal is gone.")
        #expect(ActionError.finished.terminalMessage == "This terminal has exited.")
        #expect(ActionError.unavailable.terminalMessage == "Herdr can't reach this terminal right now.")
        #expect(ActionError.other("boom").terminalMessage == "boom")
    }
}

struct TerminalActionsTests {
    @Test func screenReturnsTheText() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { _, _ in .ok(.object(["text": .string("$ ls\n"), "complete": .bool(true), "how": .string("screen")])) }
        #expect(try await TerminalActions(client: client).screen("t9", history: 200) == "$ ls\n")
        #expect(log.params("terminal.read").first?["lines"] == .int(200))
    }

    @Test func keysByNameAreSentAsGiven() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { _, _ in .ok(.object([:])) }
        try await TerminalActions(client: client).keys("t9", names: ["up", "ctrl+u"])
        #expect(log.params("terminal.keys") == [.object(["terminal": .string("t9"), "keys": .array([.string("up"), .string("ctrl+u")])])])
    }

    @Test func keysReportTheStatusTheyPressedInto() async throws {
        let client = await recordingClient(CallLog()) { _, _ in .ok(.object(["status": .string("blocked"), "turn": .int(4)])) }
        let outcome = try await TerminalActions(client: client).keys("t9", names: ["enter"])
        #expect(outcome == KeysOutcome(state: "blocked", turn: 4))
        #expect(outcome.isBlocked)
        let quiet = await recordingClient(CallLog()) { _, _ in .ok(.object(["status": .null, "turn": .int(1)])) }
        let none = try await TerminalActions(client: quiet).keys("t9", names: ["enter"])
        #expect(none.state == nil && !none.isBlocked)
    }

    @Test func putReturnsThePath() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { _, _ in .ok(.object(["path": .string("/h/files/t9/a.png"), "bytes": .int(3)])) }
        #expect(try await TerminalActions(client: client).put("t9", name: "a.png", data: Data([1, 2, 3])) == "/h/files/t9/a.png")
    }

    @Test func putWithoutAPathFails() async throws {
        let client = await recordingClient(CallLog()) { _, _ in .ok(.object([:])) }
        await #expect(throws: ActionError.self) { try await TerminalActions(client: client).put("t9", name: "a.png", data: Data()) }
    }

    @Test func interruptReturnsTheOutcome() async throws {
        let client = await recordingClient(CallLog()) { _, _ in .ok(.object(["key": .string("ctrl+c"), "outcome": .string("still_working")])) }
        #expect(try await TerminalActions(client: client).interrupt("t9") == "still_working")
    }

    @Test func closeKillsThenRemoves() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in method == "terminal.kill" ? .ok(finished) : .ok(.object(["removed": .string("t5")])) }
        try await TerminalActions(client: client).close("t5")
        #expect(log.methods == ["terminal.kill", "terminal.rm"])
        #expect(log.params("terminal.kill") == [.object(["terminal": .string("t5")])])
        #expect(log.params("terminal.rm") == [.object(["terminal": .string("t5")])])
    }

    @Test func closeWhenKillSaysFinishedAndRmSaysGone() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in method == "terminal.kill" ? .fail("finished") : .fail("not_found") }
        try await TerminalActions(client: client).close("t5")
        #expect(log.methods == ["terminal.kill", "terminal.rm"])
    }

    // Review Focus 2.
    @Test func closeOfGoneTerminalIsQuiet() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { _, _ in .fail("not_found") }
        try await TerminalActions(client: client).close("t5")
        #expect(log.methods == ["terminal.kill"])
    }

    @Test func closeOfFinishedTerminalStillRemoves() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in method == "terminal.kill" ? .fail("finished") : .ok(.object(["removed": .string("t5")])) }
        try await TerminalActions(client: client).close("t5")
        #expect(log.methods == ["terminal.kill", "terminal.rm"])
    }

    @Test func closeSurfacesOtherErrors() async throws {
        let client = await recordingClient(CallLog()) { _, _ in .fail("unavailable") }
        await #expect(throws: ActionError.unavailable) { try await TerminalActions(client: client).close("t5") }
    }

    @Test func restartKillsRunsHooksThenRemovesTheOld() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "terminal.kill": .ok(finished)
            case "terminal.run": .ok(.object(["address": .string("t77")]))
            default: .ok(.object(["removed": .string("t5")]))
            }
        }
        let t = try terminal(#"{"address":"t5","argv":["/bin/zsh","-l"],"cwd":"/x","labels":{"herdr.tab":"tbA"}}"#)
        let new = try await TerminalActions(client: client).restart(t) { address in log.add("hook", .string(address)) }
        #expect(new == "t77")
        #expect(log.methods == ["terminal.kill", "terminal.run", "hook", "terminal.rm"])
        #expect(log.params("hook") == [.string("t77")])
        #expect(log.params("terminal.rm") == [.object(["terminal": .string("t5")])])
        #expect(log.params("terminal.kill") == [.object(["terminal": .string("t5")])])
        #expect(log.params("terminal.run") == [.object(TerminalCalls.restart(t).params)])
        // Only t5 is killed or removed, never the new t77.
        #expect(!log.params("terminal.kill").contains(.object(["terminal": .string("t77")])))
        #expect(!log.params("terminal.rm").contains(.object(["terminal": .string("t77")])))
    }

    @Test func restartCarriesTheNewAddressWhenTheHookThrows() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in
            switch method {
            case "terminal.kill": .ok(finished)
            case "terminal.run": .ok(.object(["address": .string("t77")]))
            default: .ok(.object(["removed": .string("t5")]))
            }
        }
        let t = try terminal(#"{"address":"t5","argv":["/bin/zsh"],"cwd":"/x"}"#)
        await #expect(throws: RestartError.partial(newAddress: "t77", underlying: .other("write failed"))) {
            try await TerminalActions(client: client).restart(t) { _ in throw ActionError.other("write failed") }
        }
        #expect(!log.methods.contains("terminal.rm"))
    }

    @Test func restartCarriesTheNewAddressWhenRemoveFails() async throws {
        let client = await recordingClient(CallLog()) { method, _ in
            switch method {
            case "terminal.kill": .ok(finished)
            case "terminal.run": .ok(.object(["address": .string("t77")]))
            default: .fail("unavailable")
            }
        }
        let t = try terminal(#"{"address":"t5","argv":["/bin/zsh"],"cwd":"/x"}"#)
        await #expect(throws: RestartError.partial(newAddress: "t77", underlying: .unavailable)) {
            try await TerminalActions(client: client).restart(t)
        }
    }

    @Test func restartWithoutArgvOmitsTheKey() throws {
        let t = try terminal(#"{"address":"t5","cwd":"/x"}"#)
        #expect(TerminalCalls.restart(t).params["argv"] == nil)
        #expect(TerminalCalls.restart(t).params["cwd"] == .string("/x"))
    }

    @Test func markSeenOfTurnZeroWithNoLabelWritesNothing() throws {
        #expect(TerminalCalls.markSeen(try terminal(#"{"address":"t1","turn":0,"labels":{}}"#)) == nil)
    }

    @Test func restartLeavesTheOldTerminalWhenRunFails() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { method, _ in method == "terminal.kill" ? .ok(finished) : .fail("bad cwd") }
        let t = try terminal(#"{"address":"t5","argv":["/bin/zsh"],"cwd":"/gone"}"#)
        await #expect(throws: ActionError.other("bad cwd")) { try await TerminalActions(client: client).restart(t) }
        #expect(log.methods == ["terminal.kill", "terminal.run"])
    }

    @Test func markSeenSkipsWhenAlreadySeen() async throws {
        let log = CallLog()
        let client = await recordingClient(log) { _, _ in .ok(.object([:])) }
        let actions = TerminalActions(client: client)
        try await actions.markSeen(try terminal(#"{"address":"t1","turn":7,"labels":{"herdr.seen":"7"}}"#))
        #expect(log.methods.isEmpty)
        try await actions.markSeen(try terminal(#"{"address":"t1","turn":8,"labels":{"herdr.seen":"7"}}"#))
        #expect(log.methods == ["terminal.label"])
    }

    @Test func newTerminalReturnsItsAddress() async throws {
        let client = await recordingClient(CallLog()) { _, _ in .ok(.object(["address": .string("t80")])) }
        #expect(try await TerminalActions(client: client).newTerminal(NewTerminal(cwd: "/x", spaceID: "spA", tabID: "tbA")) == "t80")
    }
}
