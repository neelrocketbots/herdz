#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

/// Status strip, footer, subagent discovery and approving a subagent's prompt, against a throwaway
/// Claude agent named `herdie-e2e-sub` that this test creates. Touches no other terminal, and removes
/// that one and its scratch folder at the end.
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

    private static func waitFor(_ what: String, timeout: Int = 180, _ check: () async throws -> Bool) async throws {
        for _ in 0..<(timeout / 2) {
            if try await check() { return }
            try await Task.sleep(for: .seconds(2))
        }
        Issue.record("timed out waiting for \(what)")
        throw CancellationError()
    }

    @Test func statusFooterAndSubagentApproval() async throws {
        let scratch = NSString(string: "~/Dev/herdie/.worktrees/_bench/e2e-subagent").expandingTildeInPath
        try? FileManager.default.removeItem(atPath: scratch)
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        _ = try Self.hcCLI(["exec", "git", "-C", scratch, "init", "-q", "-b", "herdie-e2e"])
        let started = try Self.hcCLI(["run", "--bg", "--json", "--no-parent", "--name", "herdie-e2e-sub", "--cwd", scratch,
                                      "--", "claude", "--permission-mode", "default"])
        let info = try JSONDecoder().decode(JSONValue.self, from: Data(started.utf8))
        let terminal = try #require(info["address"]?.stringValue)
        defer {
            _ = try? Self.hcCLI(["kill", terminal])
            _ = try? Self.hcCLI(["rm", terminal])
            try? FileManager.default.removeItem(atPath: scratch)
        }

        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        defer { Task { await client.close() } }
        let actions = AgentActions(client: client)
        let runner = HCCommandRunner(client: client)
        func get() async throws -> JSONValue { try await client.call("terminal.get", ["terminal": .string(terminal)]) }

        try await Self.waitFor("trust prompt or idle") {
            let s = try await get()["status"]?["state"]?.stringValue
            return s == "blocked" || s == "idle"
        }
        if try await get()["status"]?["msg"]?.stringValue == "trust this folder" {
            _ = try await client.call("terminal.keys", ["terminal": .string(terminal), "keys": .array(["down", "enter"].map(JSONValue.string))])
        }
        try await Self.waitFor("idle") { try await get()["status"]?["state"]?.stringValue == "idle" }

        let pid = Int32(try #require(try await get()["foreground"]?["pid"]?.int64Value))
        let dirs = try await SessionLocator.discoverConfigDirs(client: client)
        let locator = SessionLocator(configDirs: dirs, files: HCFileReader(client: client))

        // Status strip: branch from the scratch repo; no PR (gh missing or no remote is fine).
        let repo = try await RepoStatusProbe.fetch(cwd: scratch, runner: runner)
        #expect(repo?.branch == "herdie-e2e")
        #expect(repo?.pullRequest == nil)

        // Footer: the screen has Claude Code's input box.
        let footer = TerminalFooter.lines(try await TerminalFooter.read(terminal: terminal, client: client))
        #expect(!footer.isEmpty)
        print("herdie-e2e-sub footer:\n" + footer.joined(separator: "\n"))

        try await actions.reply(terminal: terminal, text:
            "Use the Agent tool with subagent_type general-purpose, in the foreground (not in the background), "
            + "and ask the subagent to run exactly this Bash command: touch sub.txt. Do nothing else yourself.")
        try await Self.waitFor("blocked") { try await get()["status"]?["state"]?.stringValue == "blocked" }

        var located: SessionRef?
        try await Self.waitFor("session") { located = try await locator.locate(pid: pid); return located != nil }
        let session = try #require(located)
        let reader = TranscriptReader(source: HCTranscriptSource(client: client))
        let tracker = SubagentTracker(source: HCTranscriptSource(client: client), runner: runner)
        /// What the chat does: fresh reads of the main transcript and every unfinished subagent, then
        /// `resolve` against the given live prompt.
        @Sendable func target(for prompt: PromptStamp) async throws -> ApprovalTarget? {
            let main = try await reader.refresh(session: session)
            let subs = try await tracker.refresh(session: session, tails: .unfinished)
            return ApprovalTarget.resolve(main: main, subagents: subs.agents, blockedSinceMs: prompt.statusMs,
                                          listedAtSec: subs.now > 0 ? Int(subs.now) : nil, statusMsg: prompt.msg)
        }
        @Sendable func livePrompt() async throws -> PromptStamp? {
            let t = try await client.call("terminal.get", ["terminal": .string(terminal)])
            guard t["status"]?["state"]?.stringValue == "blocked" else { return nil }
            return PromptStamp(terminal: t)
        }

        var found: ApprovalTarget?
        var shown: PromptStamp?
        try await Self.waitFor("the subagent's pending call") {
            guard let prompt = try await livePrompt() else { return false }
            found = try await target(for: prompt)
            shown = prompt
            return found != nil
        }
        let asking = try #require(found)
        let prompt = try #require(shown)
        print("herdie-e2e-sub prompt: \(String(describing: prompt.msg)) -> \(asking.call.name) \(asking.call.id) \(asking.source)")
        guard case .subagent(let agentID, _) = asking.source else {
            Issue.record("expected a subagent prompt, got \(asking.source)")
            return
        }
        #expect(asking.call.name == "Bash")
        let snapshot = try await tracker.refresh(session: session, tails: .running)
        #expect(snapshot.agent(id: agentID)?.meta?.agentType == "general-purpose")
        #expect(snapshot.runningCount >= 1)

        // A stale prompt (the sheet showed another one): refused, nothing typed.
        let stale = ApprovalExpectation(toolUseID: asking.call.id,
                                        prompt: PromptStamp(statusMs: (prompt.statusMs ?? 0) + 1, msg: prompt.msg))
        do {
            try await actions.approve(terminal: terminal, decision: .yes, expected: stale) { _ in .named(asking.call.id) }
            Issue.record("approve with a stale prompt should throw")
        } catch ActionError.promptChanged {}
        // A re-check naming another call: refused, nothing typed.
        do {
            try await actions.approve(terminal: terminal, decision: .yes,
                                      expected: ApprovalExpectation(toolUseID: asking.call.id, prompt: prompt)) { _ in .named("toolu_other") }
            Issue.record("approve with a different pending call should throw")
        } catch ActionError.promptChanged {}
        #expect(!FileManager.default.fileExists(atPath: scratch + "/sub.txt"))
        #expect(try await livePrompt() == prompt, "refused approvals must leave the prompt untouched")

        // The matching prompt: Allow types keys.
        try await actions.approve(terminal: terminal, decision: .yes,
                                  expected: ApprovalExpectation(toolUseID: asking.call.id, prompt: prompt)) { live in
            try await target(for: live).map { LiveCall.named($0.call.id) } ?? .unknown
        }
        try await Self.waitFor("sub.txt") { FileManager.default.fileExists(atPath: scratch + "/sub.txt") }
        try await Self.waitFor("subagent finished") {
            try await tracker.refresh(session: session, tails: .none).agent(id: agentID)?.phase == .done
        }
        // After a turn Herdr reports `done` (idle is the state before any turn).
        try await Self.waitFor("main agent idle") {
            let s = try await get()["status"]?["state"]?.stringValue
            return s == "idle" || s == "done"
        }
        // Model and context once the main agent replied.
        try await reader.refresh(session: session)
        let usage = await reader.usage
        #expect(usage != nil)
        print("herdie-e2e-sub usage: \(String(describing: usage))")
    }
}
#endif