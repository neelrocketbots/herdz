#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

/// Shell actions against a throwaway `herdie-spike-e2e-shell`, and (when the plan 3 spike allowed it) a throwaway
/// space for a scratch folder. Touches nothing else; removes what it made.
extension LocalHCTests {
    private static func hcCLI(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["hc"] + args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func waitFor(_ what: String, seconds: Int = 20, _ check: () async throws -> Bool) async throws {
        for _ in 0..<(seconds * 2) {
            if try await check() { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        Issue.record("timed out waiting for \(what)")
        throw CancellationError()
    }

    private static func scratch(_ name: String) throws -> String {
        let path = NSString(string: "~/Dev/herdie/.worktrees/_bench/\(name)").expandingTildeInPath
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private static func layout(_ client: HCClient) async throws -> HerdrLayout {
        try HerdrLayout(doc: try await client.call("doc.get", ["name": .string("herdr-app")])["value"] ?? .null)
    }

    @Test func shellReadSendKeysSeenRestartClose() async throws {
        let dir = try Self.scratch("herdie-spike-e2e-shell")
        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        let actions = TerminalActions(client: client)
        var made: [String] = []
        defer {
            for t in made { _ = try? Self.hcCLI(["kill", t]); _ = try? Self.hcCLI(["rm", t]) }
            try? FileManager.default.removeItem(atPath: dir)
            Task { await client.close() }
        }

        let started = try await client.call("terminal.run", [
            "argv": .array([.string("/bin/zsh"), .string("-f")]), "cwd": .string(dir),
            "name": .string("herdie-spike-e2e-shell"), "no_parent": .bool(true),
            "labels": .object(["herdie.e2e": .string("1")]),
        ])
        let t = try #require(started["address"]?.stringValue)
        made.append(t)
        func screenHas(_ text: String, in address: String) async throws -> Bool {
            ScreenText.lines(try await actions.screen(address, history: TerminalCalls.screenHistory)).contains { $0.contains(text) }
        }

        // send: the output line exists only if the shell ran the command (the typed line shows the $((…)) form).
        try await actions.send(t, text: "echo herdie-$((6*7))")
        try await Self.waitFor("echo output") { try await screenHas("herdie-42", in: t) }

        // keys: ctrl+c stops a sleep, so the next command runs at once.
        try await actions.send(t, text: "sleep 60")
        try await Task.sleep(for: .seconds(1)) // let the shell start the sleep, or ^C lands on an empty prompt
        try await actions.keys(t, names: [TerminalKey.ctrlC.hcName])
        try await actions.send(t, text: "echo after-$((1+1))")
        try await Self.waitFor("ctrl+c to stop sleep") { try await screenHas("after-2", in: t) }

        // seen: the shared label follows the turn.
        let before = try await client.call("terminal.get", ["terminal": .string(t)]).decode(Terminal.self)
        try await actions.markSeen(before)
        let after = try await client.call("terminal.get", ["terminal": .string(t)]).decode(Terminal.self)
        // A plain shell never takes a turn (turn 0), so markSeen has nothing to write; a Claude pane would match.
        #expect((after.seenTurn ?? 0) == before.turn)

        // restart: same argv, cwd and labels; the old terminal is removed.
        let restarted = try await actions.restart(after)
        made.append(restarted)
        let fresh = try await client.call("terminal.get", ["terminal": .string(restarted)]).decode(Terminal.self)
        #expect(fresh.argv == ["/bin/zsh", "-f"])
        #expect(fresh.cwd == after.cwd)
        #expect(fresh.labels["herdie.e2e"] == "1")
        #expect(fresh.labels["herdr.seen"] == nil || fresh.seenTurn == 0)
        await #expect(throws: (any Error).self) { try await client.call("terminal.get", ["terminal": .string(t)]) }

        // close: gone.
        try await actions.close(restarted)
        await #expect(throws: (any Error).self) { try await client.call("terminal.get", ["terminal": .string(restarted)]) }
    }

    @Test(.enabled(if: LayoutCapabilities.newSpace != .unsupported, "spike: phone can't create spaces"))
    func throwawaySpaceTabAndTerminal() async throws {
        let dir = try Self.scratch("herdie-spike-e2e-space")
        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        let layoutActions = LayoutActions(client: client)
        let terminalActions = TerminalActions(client: client)

        func ours() async throws -> Space? { try await Self.layout(client).spaces.first { $0.folder == dir } }
        func cleanUp() async {
            if let space = try? await ours() {
                for t in space.terminalIDs { try? await terminalActions.close(t) }
                try? await layoutActions.removeSpace(space.id)
            }
            try? FileManager.default.removeItem(atPath: dir)
            await client.close()
        }

        do {
            #expect(try await ours() == nil, "a space for the scratch folder already exists")
            try await layoutActions.createSpace(folder: dir, recipe: LayoutCapabilities.newSpace)
            try await Self.waitFor("new space") { try await ours() != nil }
            var space = try #require(try await ours())
            #expect(space.tabs.count == 1)

            if LayoutCapabilities.newTab != .unsupported {
                try await layoutActions.createTab(spaceID: space.id, folder: dir, recipe: LayoutCapabilities.newTab)
                try await Self.waitFor("new tab") { try await ours()?.tabs.count == 2 }
            }
            if LayoutCapabilities.newTerminal != .unsupported {
                space = try #require(try await ours())
                let tab = try #require(space.tabs.first)
                try await layoutActions.newTerminal(NewTerminal(cwd: dir, spaceID: space.id, tabID: tab.id), recipe: LayoutCapabilities.newTerminal)
                try await Self.waitFor("second pane") { try await ours()?.tabs.first?.root.terminalIDs.count == 2 }
            }
            if let done = try await ours() {
                for t in done.terminalIDs { try await terminalActions.close(t) }
                try await layoutActions.removeSpace(done.id)
            }
            try await Self.waitFor("space removed") { try await Self.layout(client).spaces.allSatisfy { $0.folder != dir } }
            await cleanUp()
        } catch {
            await cleanUp()
            throw error
        }
    }
}
#endif
