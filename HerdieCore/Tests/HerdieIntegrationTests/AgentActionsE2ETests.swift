#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

/// Drives reply, approve and stop against a throwaway Claude agent named `herdie-e2e`.
/// (An extension of LocalHCTests so `.serialized` keeps the live-agent count stable for the probe tests.)
/// Touches only that terminal, and removes it and its scratch folder at the end.
extension LocalHCTests {
    private static func hc(_ args: [String]) throws -> String {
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

    private static func poll(timeout: Int = 120, _ what: String, _ check: () async throws -> Bool) async throws {
        for _ in 0..<(timeout / 2) {
            if try await check() { return }
            try await Task.sleep(for: .seconds(2))
        }
        Issue.record("timed out waiting for \(what)")
        throw CancellationError()
    }

    @Test func replyApproveStop() async throws {
        let scratch = NSString(string: "~/Dev/herdie/.worktrees/_bench/e2e").expandingTildeInPath
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        let started = try Self.hc(["run", "--bg", "--json", "--no-parent", "--name", "herdie-e2e", "--cwd", scratch,
                                   "--", "claude", "--permission-mode", "default"])
        let info = try JSONDecoder().decode(JSONValue.self, from: Data(started.utf8))
        let terminal = try #require(info["address"]?.stringValue)
        defer {
            _ = try? Self.hc(["kill", terminal])
            _ = try? Self.hc(["rm", terminal])
            try? FileManager.default.removeItem(atPath: scratch)
        }

        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        defer { Task { await client.close() } }
        let actions = AgentActions(client: client)

        func status() async throws -> (state: String?, msg: String?) {
            let t = try await client.call("terminal.get", ["terminal": .string(terminal)])
            return (t["status"]?["state"]?.stringValue, t["status"]?["msg"]?.stringValue)
        }

        // First launch asks to trust the folder (a permission prompt, not a tool call).
        try await Self.poll("trust prompt or idle") {
            let s = try await status()
            return s.state == "blocked" || s.state == "idle"
        }
        if try await status().msg == "trust this folder" {
            _ = try await client.call("terminal.keys", ["terminal": .string(terminal), "keys": .array(["down", "enter"].map(JSONValue.string))])
        }
        try await Self.poll("idle") { try await status().state == "idle" }

        // Locate the transcript.
        let t0 = try await client.call("terminal.get", ["terminal": .string(terminal)])
        let pid = Int32(try #require(t0["foreground"]?["pid"]?.int64Value))
        let dirs = try await SessionLocator.discoverConfigDirs(client: client)
        let locator = SessionLocator(configDirs: dirs, files: HCFileReader(client: client))
        var located: SessionRef?
        try await Self.poll("session file", { located = try await locator.locate(pid: pid); return located != nil })
        let ref = try #require(located)
        // One reader across all polls: refreshes with nothing new must be quiet no-ops.
        let reader = TranscriptReader(source: HCTranscriptSource(client: client))
        @Sendable func transcript() async throws -> Transcript {
            try await reader.refresh(session: ref)
        }

        // Reply: a prompt that needs a permission (writing a file).
        try await actions.reply(terminal: terminal, text: "Create a file named e2e.txt containing the word herdie, using the Write tool. Do nothing else.")
        try await Self.poll("blocked") { try await status().state == "blocked" }

        // The transcript shows the pending tool_use.
        var pending: ToolCall?
        try await Self.poll("pending tool_use") {
            pending = try await transcript().pendingToolUse
            return pending != nil
        }
        let call = try #require(pending)
        #expect(call.name == "Write")

        // Approve with the re-check, then the transcript shows its result.
        // Bound to the prompt as it is now (what a sheet would have shown).
        let shown = PromptStamp(terminal: try await client.call("terminal.get", ["terminal": .string(terminal)]))
        try await actions.approve(terminal: terminal, decision: .yes,
                                  expected: ApprovalExpectation(toolUseID: call.id, prompt: shown)) { _ in
            try await transcript().pendingToolUse.map { LiveCall.named($0.id) } ?? .unknown
        }
        var result: ToolResult?
        try await Self.poll("tool_result") {
            let t = try await transcript()
            for case .tool(let c) in t.items where c.id == call.id { result = c.result }
            return result != nil
        }
        #expect(result?.isError == false)
        #expect(FileManager.default.fileExists(atPath: scratch + "/e2e.txt"))
        try await Self.poll("done") { try await status().state != "working" }

        // Stop returns an outcome.
        let outcome = try await actions.stop(terminal: terminal)
        print("herdie-e2e stop outcome: \(outcome)")
        #expect(!outcome.isEmpty)
    }
}
#endif
