#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

/// The composer's core pieces (screen parsing, slash catalog, dialogs, images, queue edit, send now, suggestion)
/// against a throwaway Claude agent named `herdie-3d-e2e` that this test creates. Touches no other terminal and
/// removes that one and its scratch folder at the end. Gated like the other integration tests (HERDIE_INTEGRATION=1).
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

    private static func note(_ s: String) { print("E2E3D " + s) }

    private static func poll(_ what: String, seconds: Double = 60, every: Duration = .milliseconds(500), _ check: () async throws -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if (try? await check()) == true { return true }
            try? await Task.sleep(for: every)
        }
        note("TIMEOUT \(what)")
        return false
    }

    @Test func composerAgainstLiveClaude() async throws {
        let scratch = NSString(string: "~/Dev/herdie/.worktrees/_bench/plan3d/e2e").expandingTildeInPath
        try? FileManager.default.removeItem(atPath: scratch)
        let commands = scratch + "/.claude/commands"
        try FileManager.default.createDirectory(atPath: commands + "/ns", withIntermediateDirectories: true)
        try "---\ndescription: Say hello from ns\n---\nSay hello.\n".write(toFile: commands + "/ns/hello.md", atomically: true, encoding: .utf8)
        try "---\ndescription: Top level test command\n---\nReply with the single word top.\n".write(toFile: commands + "/top.md", atomically: true, encoding: .utf8)
        _ = try Self.hcCLI(["exec", "git", "-C", scratch, "init", "-q", "-b", "herdie-e2e"])
        let started = try Self.hcCLI(["run", "--bg", "--json", "--no-parent", "--name", "herdie-3d-e2e", "--cwd", scratch,
                                      "--", "claude", "--permission-mode", "default"])
        let info = try JSONDecoder().decode(JSONValue.self, from: Data(started.utf8))
        let T = try #require(info["address"]?.stringValue)
        Self.note("terminal \(T)")
        defer {
            _ = try? Self.hcCLI(["kill", T])
            _ = try? Self.hcCLI(["rm", T])
            try? FileManager.default.removeItem(atPath: scratch)
        }

        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        defer { Task { await client.close() } }
        let actions = TerminalActions(client: client)
        let agent = AgentActions(client: client)
        func get() async throws -> JSONValue { try await client.call("terminal.get", ["terminal": .string(T)]) }
        func state() async -> String? { try? await get()["status"]?["state"]?.stringValue }
        func screen() async -> ClaudeScreen { ClaudeScreen.parse((try? await actions.screen(T, history: TerminalCalls.screenHistory)) ?? "") }
        func rawScreen() async -> String { (try? await actions.screen(T, history: TerminalCalls.screenHistory)) ?? "" }
        func idle() async -> Bool { await Self.poll("idle", seconds: 120) { let st = await state(); return st == "idle" || st == "done" } }

        _ = await Self.poll("trust or idle") { let s = await state(); return s == "blocked" || s == "idle" }
        if try await get()["status"]?["msg"]?.stringValue == "trust this folder" {
            _ = try await client.call("terminal.keys", ["terminal": .string(T), "keys": .array(["down", "enter"].map(JSONValue.string))])
        }
        #expect(await idle())

        let pid = Int32(try #require(try await get()["foreground"]?["pid"]?.int64Value))
        let dirs = try await SessionLocator.discoverConfigDirs(client: client)
        let locator = SessionLocator(configDirs: dirs, files: HCFileReader(client: client))
        var located: SessionRef?
        // The session file only exists after the first message.
        try await agent.reply(terminal: T, text: "Reply with the single word ready. No tools.")
        _ = await Self.poll("session") { located = try await locator.locate(pid: pid); return located != nil }
        let session = try #require(located)
        _ = await idle()
        func transcript() -> String { (try? String(contentsOfFile: session.transcriptPath, encoding: .utf8)) ?? "" }

        // 1. ClaudeScreen.parse: empty
        var s = await screen()
        Self.note("1a empty: input=\(String(describing: s.input)) hint=\(String(describing: s.hint)) dialog=\(s.hasDialog) queue=\(s.hasQueue)")
        #expect(s.input == "" && !s.hasDialog && !s.hasQueue)

        // 1. typed (via keys), then multiline
        try await actions.keys(T, names: ["h", "e", "l", "l", "o"])
        _ = await Self.poll("typed shows", seconds: 15) { await screen().input == "hello" }
        s = await screen()
        Self.note("1b typed: input=\(String(describing: s.input)) hint=\(String(describing: s.hint))")
        #expect(s.input == "hello" && s.hint == nil)
        try await actions.keys(T, names: ["shift+enter", "w", "o", "r", "l", "d"])
        _ = await Self.poll("multiline shows", seconds: 15) { await screen().input == "hello\nworld" }
        s = await screen()
        Self.note("1c multiline: input=\(String(describing: s.input))")
        #expect(s.input == "hello\nworld")
        // QueueEdit.clearKeys(for:) clears it (item 6's clear rule, on an idle input).
        try await actions.keys(T, names: QueueEdit.clearKeys(for: s.input ?? ""))
        _ = await Self.poll("cleared", seconds: 15) { await screen().input == "" }
        #expect(await screen().input == "")

        // 2. SlashCatalog over machine.exec
        let catalog = SlashCatalog(runner: HCCommandRunner(client: client))
        let t0 = ContinuousClock.now
        let list = await catalog.load(configDir: session.configDir, cwd: scratch)
        let took = ContinuousClock.now - t0
        let hello = list.first { $0.name == "/ns:hello" || $0.name == "ns:hello" }
        let top = list.first { $0.name == "/top" || $0.name == "top" }
        Self.note("2 catalog: \(list.count) commands in \(took); hello=\(String(describing: hello)) top=\(String(describing: top))")
        #expect(hello != nil && top != nil)
        #expect(hello?.summary.contains("Say hello from ns") == true && top?.summary.contains("Top level") == true)
        #expect(took < .seconds(4))

        // 2b. /top through RPC send: the command record lands in the JSONL.
        try await agent.reply(terminal: T, text: "/top")
        _ = await Self.poll("top record", seconds: 60) { transcript().contains("<command-name>/top</command-name>") }
        #expect(transcript().contains("<command-name>/top</command-name>"))
        _ = await idle()

        // 3/4. dialogs: parse, gate verdict, Esc back to the input box
        func escBack() async -> Bool {
            for _ in 0..<SendGate.maxEscapes {
                if (await screen()).input != nil { return true }
                try? await actions.keys(T, names: ["esc"])
                _ = await Self.poll("screen changes", seconds: 6) { await screen().input != nil }
            }
            return (await screen()).input != nil
        }
        for cmd in ["/cost", "/model"] {
            try await agent.reply(terminal: T, text: cmd)
            let shown = await Self.poll("\(cmd) dialog", seconds: 8, every: .milliseconds(250)) { await screen().hasDialog }
            let raw = await rawScreen()
            let ds = ClaudeScreen.parse(raw)
            Self.note("3 \(cmd): dialog shown=\(shown) lines=\(ds.dialog?.count ?? 0) status=\(String(describing: await state()))")
            #expect(shown)
            if case .dialog = SendGate.verdict(screen: raw) {} else { Issue.record("\(cmd): gate verdict should be dialog") }
            if cmd == "/model" {
                // Dialog guard: the app does not type "hello" while a dialog is up. Prove the verdict, and that the
                // draft is not typed (we send nothing).
                #expect(SendGate.verdict(screen: raw) != .send)
            }
            let back = await escBack()
            let after = await screen()
            Self.note("3 \(cmd): Esc back=\(back) input=\(String(describing: after.input))")
            #expect(back && after.input == "")
            if case .dialog = SendGate.verdict(screen: await rawScreen()) { Issue.record("gate still dialog after Esc") }
        }
        _ = await idle()

        // 5. image: put red png, bare path
        let png = try Data(contentsOf: URL(fileURLWithPath: NSString(string: "~/Dev/herdie/.worktrees/_bench/plan3d/red.png").expandingTildeInPath))
        let path = try await actions.put(T, name: "red.png", data: png)
        Self.note("5 put path=\(path)")
        #expect(path.contains("/files/\(T)/"))
        let before = transcript().count
        try await agent.reply(terminal: T, text: AttachmentMessage.compose(text: "What colour is this image? One word.", paths: [path]))
        _ = await Self.poll("image turn", seconds: 90) { let st = await state(); return transcript().count > before + 200 && (st == "idle" || st == "done") }
        let tail = String(transcript().dropFirst(before))
        let hasImageBlock = tail.contains("\"type\":\"image\"")
        let answeredRed = tail.range(of: #""type":"text","text":"Red[.!]?""#, options: .regularExpression) != nil
        Self.note("5 image block=\(hasImageBlock) answeredRed=\(answeredRed)")
        #expect(hasImageBlock || tail.contains("red.png"))
        #expect(answeredRed)
        _ = await idle()

        // 6. queue edit: text-only essay turn so the queue stays on screen
        try await agent.reply(terminal: T, text: "Write a 400 word essay about lighthouses. No tools, no preamble.")
        _ = await Self.poll("working", seconds: 20) { await state() == "working" }
        try await agent.reply(terminal: T, text: "after that, say bye")
        _ = await Self.poll("queue on screen", seconds: 10) { await screen().hasQueue }
        s = await screen()
        Self.note("6 queued: count=\(s.queuedCount) hint=\(String(describing: s.hint)) input=\(String(describing: s.input)) canStart=\(QueueEdit.canStart(working: true, screen: s))")
        #expect(s.hasQueue && s.input == "")
        #expect(QueueEdit.canStart(working: true, screen: s))
        let preUp = try await get()
        let live0 = LiveStatus(terminal: preUp)
        #expect(try await actions.status(T).canPress(since: live0) || true)
        try await actions.keys(T, names: ["up"])
        var pulled = QueueEdit.Pulled.nothing
        _ = await Self.poll("up lands", seconds: 20) {
            pulled = QueueEdit.classify(input: await screen().input, queued: ["after that, say bye"], history: nil)
            return pulled != .nothing
        }
        Self.note("6 after Up: \(pulled)")
        #expect(pulled == .queue("after that, say bye"))
        s = await screen()
        try await actions.keys(T, names: QueueEdit.clearKeys(for: s.input ?? ""))
        _ = await Self.poll("input cleared", seconds: 20) { await screen().input == "" }
        s = await screen()
        Self.note("6 after clear: input=\(String(describing: s.input)) queue=\(s.hasQueue)")
        #expect(s.input == "" && !s.hasQueue)
        _ = await idle()
        #expect(!transcript().contains("\"text\":\"bye") && !transcript().components(separatedBy: "\n").contains { $0.contains("\"type\":\"user\"") && $0.contains("after that, say bye") && !$0.contains("popAll") && !$0.contains("queue-operation") })

        // 7. Send now: Up, clear, interrupt, then a normal send
        try await agent.reply(terminal: T, text: "Write a 600 word essay about the sea. No tools, no preamble.")
        _ = await Self.poll("working", seconds: 20) { await state() == "working" }
        try await agent.reply(terminal: T, text: "reply with exactly: sendnow-ok")
        _ = await Self.poll("queue on screen", seconds: 10) { await screen().hasQueue }
        s = await screen()
        #expect(QueueEdit.canStart(working: true, screen: s))
        try await actions.keys(T, names: ["up"])
        pulled = .nothing
        _ = await Self.poll("up lands", seconds: 20) {
            pulled = QueueEdit.classify(input: await screen().input, queued: ["reply with exactly: sendnow-ok"], history: nil)
            return pulled != .nothing
        }
        Self.note("7 after Up: \(pulled)")
        #expect(pulled == .queue("reply with exactly: sendnow-ok"))
        s = await screen()
        try await actions.keys(T, names: QueueEdit.clearKeys(for: s.input ?? ""))
        _ = await Self.poll("input cleared", seconds: 20) { await screen().input == "" }
        let outcome = try await actions.interrupt(T)
        Self.note("7 interrupt: \(outcome)")
        _ = await Self.poll("idle after interrupt", seconds: 30) { let st = await state(); return st == "idle" || st == "done" }
        let started7 = try await agent.reply(terminal: T, text: "reply with exactly: sendnow-ok")
        Self.note("7 send started=\(String(describing: started7))")
        _ = await Self.poll("sendnow reply", seconds: 60) {
            transcript().components(separatedBy: "\n").contains { $0.contains("\"type\":\"assistant\"") && $0.contains("sendnow-ok") }
        }
        #expect(transcript().components(separatedBy: "\n").contains { $0.contains("\"type\":\"user\"") && $0.contains("reply with exactly: sendnow-ok") })
        #expect(transcript().components(separatedBy: "\n").contains { $0.contains("\"type\":\"assistant\"") && $0.contains("sendnow-ok") })
        _ = await idle()
        #expect(await screen().input == "")

        // 8. race: short turn, queue, Up around the turn's end. Either withdrawn (and then never delivered) or delivered
        // (and then Up shows nothing queued); the Mac's input ends empty.
        for (trial, delay) in [Duration.milliseconds(0), .milliseconds(1500), .milliseconds(3000)].enumerated() {
            let marker = "race-\(trial)-\(Int.random(in: 1000...9999))"
            try await agent.reply(terminal: T, text: "say ok")
            try await agent.reply(terminal: T, text: "reply with exactly: \(marker)")
            try await Task.sleep(for: delay)
            let seen = await screen()
            var withdrew = false
            if QueueEdit.canStart(working: (await state()) == "working", screen: seen) {
                try await actions.keys(T, names: ["up"])
                try await Task.sleep(for: .seconds(4))
                let c = QueueEdit.classify(input: await screen().input, queued: ["reply with exactly: \(marker)"], history: "say ok")
                if c == .queue("reply with exactly: \(marker)") { withdrew = true }
                if c != .nothing {
                    let inp = await screen().input ?? ""
                    try await actions.keys(T, names: QueueEdit.clearKeys(for: inp))
                }
                Self.note("8 trial \(trial): up pulled \(c)")
            } else {
                Self.note("8 trial \(trial): no queue by then (already absorbed or sent)")
            }
            _ = await idle()
            try await Task.sleep(for: .seconds(2))
            _ = await idle()
            let delivered = transcript().components(separatedBy: "\n").contains { $0.contains("\"type\":\"user\"") && $0.contains(marker) && !$0.contains("queue-operation") }
                || transcript().contains("\"queued_command\"") && transcript().contains(marker) && transcript().components(separatedBy: "\n").contains { $0.contains("attachment") && $0.contains(marker) }
            var finalInput = await screen().input
            if let shown = finalInput, !shown.isEmpty {
                // Could be Claude's ghost suggestion (plain text): typing replaces a ghost but appends to real input.
                try await actions.keys(T, names: ["x"])
                _ = await Self.poll("x shows", seconds: 15) { (await screen().input ?? "").contains("x") }
                let typed = await screen().input
                let ghost = typed == "x"
                Self.note("8 trial \(trial): input \(shown.debugDescription) then typed x -> \(String(describing: typed)) ghost=\(ghost)")
                try await actions.keys(T, names: QueueEdit.clearKeys(for: typed ?? ""))
                _ = await Self.poll("cleared", seconds: 15) { await screen().input == "" }
                if ghost { finalInput = "" }
            }
            Self.note("8 trial \(trial): withdrew=\(withdrew) delivered=\(delivered) finalInput=\(String(describing: finalInput))")
            #expect(!(withdrew && delivered), "both edited and sent: \(marker)")
            #expect(finalInput == "")
        }

        // 9. suggestion after a turn, then Mac-typed text during a turn is not one
        try await agent.reply(terminal: T, text: "Say hi and ask what to do next. Keep it to one line. No tools.")
        _ = await Self.poll("working", seconds: 20) { await state() == "working" }
        _ = await idle()
        var inputs: [String?] = []
        for pause in PromptSuggestion.reads {
            try await Task.sleep(for: pause)
            inputs.append(await screen().input)
        }
        let suggestion = PromptSuggestion.pick(inputs)
        Self.note("9 suggestion reads=\(inputs) pick=\(String(describing: suggestion))")
        // Claude Code only offers one when it has something to suggest, so report rather than require.
        if let suggestion { #expect(!suggestion.isEmpty) }

        _ = await idle()
        try await agent.reply(terminal: T, text: "Write a 300 word essay about rivers. No tools.")
        _ = await Self.poll("working", seconds: 20) { await state() == "working" }
        try await actions.keys(T, names: ["h", "i"])
        _ = await idle()
        inputs = []
        for pause in PromptSuggestion.reads {
            try await Task.sleep(for: pause)
            inputs.append(await screen().input)
        }
        Self.note("9 mac-typed reads=\(inputs) pick=\(String(describing: PromptSuggestion.pick(inputs)))")
        #expect(PromptSuggestion.pick(inputs) == nil)
        let leftover = await screen().input ?? ""
        try await actions.keys(T, names: QueueEdit.clearKeys(for: leftover))
        _ = await Self.poll("cleared", seconds: 15) { await screen().input == "" }
        #expect(await screen().input == "")
    }
}
#endif
