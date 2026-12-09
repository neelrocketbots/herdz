#if DEBUG
import Foundation
import HerdzCore

/// `-herdzPreviewSubagents`: a chat waiting on a foreground subagent that asks to run a command,
/// a finished background subagent with its notice, the status strip, and a Terminal footer.
enum SubagentPreviewData {
    static let mainPath = "/preview/projects/-r/s1.jsonl"
    static let dir = SubagentPaths.directory(transcriptPath: mainPath)

    static let main = #"""
{"type":"user","uuid":"u1","sessionId":"s1","message":{"role":"user","content":"Clean the build and check the tests"}}
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"I'll hand the test run to a background agent and clean up with another."},{"type":"tool_use","id":"toolu_bg","name":"Agent","input":{"description":"Run the tests","subagent_type":"general-purpose","model":"sonnet","prompt":"Run the tests."}}],"usage":{"input_tokens":2,"cache_creation_input_tokens":800,"cache_read_input_tokens":268000}}}
{"type":"user","uuid":"u2","sessionId":"s1","message":{"role":"user","content":[{"tool_use_id":"toolu_bg","type":"tool_result","content":[{"type":"text","text":"Async agent launched successfully.\nagentId: b2 (internal ID)"}]}]}}
{"type":"user","uuid":"u3","sessionId":"s1","message":{"role":"user","content":"<task-notification>\n<task-id>b2</task-id>\n<tool-use-id>toolu_bg</tool-use-id>\n<status>completed</status>\n<summary>Agent \"Run the tests\" finished</summary>\n<result>All 42 tests pass.\n\nNo flaky ones this run; the slowest suite took 8 s.</result>\n<usage><subagent_tokens>9000</subagent_tokens><tool_uses>5</tool_uses><duration_ms>94000</duration_ms></usage>\n</task-notification>"}}
{"type":"assistant","uuid":"a1b","sessionId":"s1","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"toolu_dev","name":"Bash","input":{"command":"npm run dev","description":"Start the dev server","run_in_background":true}}]}}
{"type":"user","uuid":"u3b","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_dev","content":"Command running in background with ID: bgs1. Output is being written to: /private/tmp/claude/tasks/bgs1.output."}]}}
{"type":"assistant","uuid":"a2","sessionId":"s1","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"toolu_fg","name":"Agent","input":{"description":"Clean the build","subagent_type":"general-purpose","model":"haiku","prompt":"Remove build output."}}],"usage":{"input_tokens":2,"cache_creation_input_tokens":300,"cache_read_input_tokens":270000}}}
"""#

    static let cleaner = #"""
{"isSidechain":true,"agentId":"a1","type":"user","uuid":"c-u1","message":{"role":"user","content":"Remove build output."}}
{"isSidechain":true,"agentId":"a1","type":"assistant","uuid":"c-a1","message":{"model":"claude-haiku-5-5","content":[{"type":"text","text":"Removing the build folder."},{"type":"tool_use","id":"toolu_sub","name":"Bash","input":{"command":"rm -rf .build","description":"Remove build output"}}]}}
"""#

    static let tester = #"""
{"isSidechain":true,"agentId":"b2","type":"user","uuid":"t-u1","message":{"role":"user","content":"Run the tests."}}
{"isSidechain":true,"agentId":"b2","type":"assistant","uuid":"t-a1","message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"All 42 tests pass.\n\nNo flaky ones this run; the slowest suite took 8 s."}]}}
"""#

    static let footer = """
    ╭──────────────────────────────────────────╮
    │ >                                        │
    ╰──────────────────────────────────────────╯
      Opus 5.5 · 27% context · plan-3c
      ⏵⏵ auto mode on (shift+tab to cycle)
      5h ████████░░ 80% · resets 18:00
    """

    /// `-herdzPreviewRelay`: a message for the cleaner, relayed by the main agent, as the transcript records it.
    static var relayLine: String {
        let text = SubagentRelay.message(description: "Clean the build", agentID: "a1", text: "Keep the cache folder.")
        let content = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return #"{"type":"user","uuid":"u9","sessionId":"s1","message":{"role":"user","content":"# + content + "}}"
    }

    static let outputPath = "/private/tmp/claude/tasks/bgs1.output"
    static let outputLog = (1...30).map { "  vite: hmr update /src/page\($0).tsx" }.joined(separator: "\n") + "\n  ✓ ready in 412 ms"

    static var files: [String: String] {
        [
            outputPath: outputLog + "\n",
            mainPath: main + "\n" + (ProcessInfo.processInfo.arguments.contains("-herdzPreviewRelay") ? relayLine + "\n" : ""),
            SubagentPaths.transcript(directory: dir, id: "a1"): cleaner + "\n",
            SubagentPaths.meta(directory: dir, id: "a1"): #"{"agentType":"general-purpose","description":"Clean the build","toolUseId":"toolu_fg","model":"haiku"}"#,
            SubagentPaths.transcript(directory: dir, id: "b2"): tester + "\n",
            SubagentPaths.meta(directory: dir, id: "b2"): #"{"agentType":"general-purpose","description":"Run the tests","toolUseId":"toolu_bg","model":"sonnet","finished":true}"#,
        ]
    }

    struct Source: TranscriptSource {
        func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
            guard let text = SubagentPreviewData.files[path] else {
                throw HCError.rpc(code: -32000, message: "no file", kind: "not_found", hint: nil)
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { String($0) + "\n" }
            let first = max(offset, 1)
            let end = limit.map { min(lines.count, first - 1 + $0) } ?? lines.count
            let slice = first <= end ? lines[(first - 1)..<end].joined() : ""
            return FileReadResult(first: first, last: first <= end ? end : first - 1, lines: lines.count, text: slice)
        }
    }

    struct Runner: CommandRunner {
        func run(_ line: String, timeout: Int) async throws -> ExecResult {
            let now = Int(Date().timeIntervalSince1970)
            let out = line.hasPrefix("git -C")
                ? "plan-3c\n\u{1E}{\"number\":123,\"state\":\"OPEN\",\"url\":\"https://github.com/o/r/pull/123\"}"
                : line.hasPrefix("date +%s; for p in")
                ? "\(now)\n\(now - 130) \(now - 1)   ✓ ready in 412 ms\n"
                : "\(now)\n\(now - 95) \(now - 2) 3 agent-a1.jsonl\n\(now - 394) \(now - 300) 5 agent-b2.jsonl\n"
            return ExecResult(code: 0, stdout: Data(out.utf8))
        }
    }

    @MainActor static func model(blocked: Bool) -> ChatModel {
        let store = HerdrStore()
        store.applySnapshot(seq: 1, terminals: [
            .object([
                "address": .string("t1"), "state": .string("live"), "turn": .int(3),
                "status_ms": .int(Int64(Date().timeIntervalSince1970 * 1000)),
                "labels": .object(["where": .string("herdz / 1")]),
                "status": .object(["app": .string("claude-code"), "state": .string(blocked ? "blocked" : "working")]),
                "foreground": .object(["pid": .int(42), "name": .string("claude"), "argv": .array([.string("claude")]), "cwd": .string("/r")]),
            ]),
        ])
        let session = SessionRef(configDir: "/preview", sessionID: "s1", cwd: "/r", transcriptPath: mainPath, updatedAt: nil)
        let deps = ChatDeps(
            locate: { _ in session }, source: Source(), send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, expected, pending in _ = try await pending(expected.prompt ?? PromptStamp(statusMs: nil, msg: nil)) },
            runner: Runner(), screen: { _ in footer })
        return ChatModel(terminalID: "t1", store: store, deps: deps)
    }
}
#endif
