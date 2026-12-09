#if DEBUG
import SwiftUI
import UIKit
import Synchronization
import HerdzCore

/// In-memory transcript for `-herdzPreviewChat` and #Preview.
struct PreviewTranscriptSource: TranscriptSource {
    static let basic = #"""
{"type":"permission-mode","permissionMode":"default","sessionId":"s1"}
{"type":"user","uuid":"u1","sessionId":"s1","message":{"role":"user","content":"Add a README"}}
{"type":"user","uuid":"u1m","isMeta":true,"sessionId":"s1","message":{"role":"user","content":"<command-name>/clear</command-name>"}}
{"type":"assistant","uuid":"a1","sessionId":"s1","message":{"model":"claude-opus-4-8","usage":{"input_tokens":122000},"content":[{"type":"thinking","thinking":"Plan it."},{"type":"text","text":"I'll write it."},{"type":"tool_use","id":"toolu_1","name":"Write","input":{"file_path":"/r/README.md","content":"# R\n"}}]}}
{"type":"user","uuid":"u2","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"File created"}]}}
{"type":"assistant","uuid":"a2","sessionId":"s1","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent chatter"}]}}
{"type":"assistant","uuid":"a3","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_2","name":"Bash","input":{"command":"rm -rf build"}},{"type":"server_tool_use","id":"x"}]}}
{"type":"user","uuid":"h1","sessionId":"s1","message":{"role":"user","content":"<command-name>/review</command-name>\n<command-message>review</command-message>\n<command-args>PR 108</command-args>"}}
{"type":"user","uuid":"h2","sessionId":"s1","message":{"role":"user","content":"<task-notification>\n<status>completed</status>\n<summary>Background command \"Run tests\" completed (exit code 0)</summary>\n<result>All 42 tests passed.</result>\n</task-notification>"}}
{"type":"assistant","uuid":"a4","sessionId":"s1","message":{"content":[{"type":"text","text":"## Done\n\nUpdated `Sources/Chat.swift:40` and the [README](README.md). Run `cat rev-out.txt` then `git status`, or see [`docs`](https://herdr.dev). Details on [herdr.dev](https://herdr.dev).\n\n```swift\nlet x = 42 // answer\n```\n\nPR https://github.com/example/herdz/pull/12/files#diff-abc and apple/swift#70000. Mail me@example.com."}]}}
{"type":"system","subtype":"turn_duration","sessionId":"s1"}
"""#
    /// No messages yet (`-herdzPreviewEmpty`).
    static let empty = #"{"type":"permission-mode","permissionMode":"default","sessionId":"s1"}"#
    /// The pasted-image message's uuid in `withImage`.
    static let imageUUID = "5f0c2a9e-1b7d-4c3e-9a8f-2d6b0e4c7a11"

    /// `basic` plus a message with a pasted image before the last reply (the default `-herdzPreviewChat`).
    static let withImage: String = {
        let data = FilePreviewData.gradientPNG.base64EncodedString()
        let line = #"{"type":"user","uuid":"\#(imageUUID)","sessionId":"s1","imagePasteIds":[1],"message":{"role":"user","content":[{"type":"text","text":"[Image #1] like this"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(data)"}}]}}"#
        return basic.replacingOccurrences(of: #"{"type":"assistant","uuid":"a4""#, with: line + "\n" + #"{"type":"assistant","uuid":"a4""#)
    }()

    /// 600 assistant messages, for checking paging (`-herdzPreviewSlow`).
    static let long = (1...600).map { n in
        #"{"type":"assistant","uuid":"L\#(n)","sessionId":"s1","message":{"content":[{"type":"text","text":"Message \#(n)\n\nA paragraph of filler so each row takes some room on screen."}]}}"#
    }.joined(separator: "\n")

    /// `basic` with a long, multi-line pending command (`-herdzPreviewLongPrompt`).
    static let longPrompt = basic.replacingOccurrences(
        of: #""command":"rm -rf build""#,
        with: #""command":"rm -rf build dist .cache node_modules/.vite && \\\n  git clean -fdx -e .env -e .env.local && \\\n  npm ci --prefer-offline --no-audit && \\\n  npm run build -- --mode production --sourcemap""#)

    /// `withImage` plus two background commands: "Run tests" (its notice says done) and `npm run dev`, still running
    /// (`-herdzPreviewBackground`). Their `.output` files read as a few lines of log.
    static let withBackground: String = {
        let bg = [
            #"{"type":"assistant","uuid":"b1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_bg1","name":"Bash","input":{"command":"npm test","description":"Run tests","run_in_background":true}}]}}"#,
            #"{"type":"user","uuid":"b1r","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bg1","content":"Command running in background with ID: bgq1. Output is being written to: /private/tmp/claude/tasks/bgq1.output."}]}}"#,
            #"{"type":"assistant","uuid":"b2","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_bg2","name":"Bash","input":{"command":"npm run dev","run_in_background":true}}]}}"#,
            #"{"type":"user","uuid":"b2r","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bg2","content":"Command running in background with ID: bgd2. Output is being written to: /private/tmp/claude/tasks/bgd2.output."}]}}"#,
        ].joined(separator: "\n")
        let notice = #"{"type":"user","uuid":"h2","#
        return withImage
            .replacingOccurrences(of: notice, with: bg + "\n" + notice)
            .replacingOccurrences(of: #"<task-notification>\n<status>"#, with: #"<task-notification>\n<task-id>bgq1</task-id>\n<status>"#)
    }()
    /// `withImage` plus an answered question, an approved plan and a Bash denied with a note (`-herdzPreviewAnswers`).
    static let withAnswers: String = {
        let denied = #"The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file). To tell you how to proceed, the user said:\nUse ls instead\n\nNote: The user's next message may contain a correction or preference."#
        let rows = [
            #"{"type":"assistant","uuid":"q1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_q","name":"AskUserQuestion","input":{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red"},{"label":"Blue"}]},{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Ham"},{"label":"Mushroom"}]}]}}]}}"#,
            #"{"type":"user","uuid":"q1r","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_q","content":"User has answered your questions: \"Which colour?\"=\"Red\", \"Which toppings?\"=\"Ham, Mushroom\". You can now continue with the user's answers in mind."}]}}"#,
            ##"{"type":"assistant","uuid":"p1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_p","name":"ExitPlanMode","input":{"plan":"# Plan: create plan-out.txt\n\n1. Write it."}}]}}"##,
            #"{"type":"user","uuid":"p1r","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_p","content":"User has approved your plan. You can now start coding."}]}}"#,
            #"{"type":"assistant","uuid":"d1","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_d","name":"Bash","input":{"command":"find . -name '*.log'"}}]}}"#,
            #"{"type":"user","uuid":"d1r","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_d","is_error":true,"content":"\#(denied)"}]}}"#,
            #"{"type":"user","uuid":"d1i","sessionId":"s1","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#,
        ].joined(separator: "\n")
        let anchor = #"{"type":"assistant","uuid":"a4""#
        return withImage.replacingOccurrences(of: anchor, with: rows + "\n" + anchor)
    }()
    static let outputLog = (1...40).map { "  VITE ready · line \($0)" }.joined(separator: "\n")

    var text = PreviewTranscriptSource.withImage
    /// Per-read delay, like a slow link.
    var delay: Duration = .zero

    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        if delay > .zero { try await Task.sleep(for: delay) }
        let text = path.hasSuffix(".output") ? Self.outputLog : text
        let lines = text.split(separator: "\n").map { String($0) + "\n" }
        let first = max(offset, 1)
        let end = limit.map { min(lines.count, first - 1 + $0) } ?? lines.count
        let slice = first <= end ? lines[(first - 1)..<end].joined() : ""
        return FileReadResult(first: first, last: first - 1 + (first <= end ? end - first + 1 : 0), lines: lines.count, text: slice)
    }
}

/// A transcript that grows while Claude works (`-herdzPreviewStream`): one record every `every` after launch,
/// alternating reply text and a Bash call with its result, like a long turn being written.
struct StreamingTranscriptSource: TranscriptSource {
    let start = ContinuousClock.now
    var every: Duration = .milliseconds(700)
    var base = PreviewTranscriptSource.long + "\n" + PreviewTranscriptSource.withImage
    /// Per-read delay, like a link: pages land while new rows arrive.
    var delay: Duration = .milliseconds(300)

    static func record(_ n: Int) -> String {
        switch n % 3 {
        case 0: #"{"type":"assistant","uuid":"s\#(n)","sessionId":"s1","message":{"content":[{"type":"text","text":"Streamed reply \#(n)"}]}}"#
        case 1: #"{"type":"assistant","uuid":"s\#(n)","sessionId":"s1","message":{"content":[{"type":"tool_use","id":"toolu_s\#(n)","name":"Bash","input":{"command":"echo step \#(n)"}}]}}"#
        default: #"{"type":"user","uuid":"s\#(n)","sessionId":"s1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_s\#(n - 1)","content":"step \#(n - 1)"}]}}"#
        }
    }

    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        let count = Int((ContinuousClock.now - start) / every)
        let text = ([base] + (0..<count).map(Self.record)).joined(separator: "\n")
        return try await PreviewTranscriptSource(text: text, delay: delay).read(path: path, offset: offset, limit: limit)
    }
}

/// Answers the pasted-image `grep` from the preview transcript, the subagent listing (the Mac's clock, no
/// subagents), and everything else like the file preview's runner.
struct TranscriptGrepRunner: CommandRunner {
    let text: String
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        if line == SubagentPaths.listLine(directory: SubagentPaths.directory(transcriptPath: ChatPreviewData.transcriptPath)) {
            return ExecResult(code: 0, stdout: Data("\(Int(Date().timeIntervalSince1970))\n".utf8))
        }
        guard line.hasPrefix("grep "), let match = line.firstMatch(of: /"uuid":"([0-9a-fA-F-]{36})"/) else {
            return try await FilePreviewData.Runner().run(line, timeout: timeout)
        }
        let key = #""uuid":"\#(match.1)""#
        guard let found = text.split(separator: "\n").first(where: { $0.contains(key) }) else { return ExecResult(code: 1, stdout: Data()) }
        return ExecResult(code: 0, stdout: Data((found + "\n").utf8))
    }
}

/// A fake Mac screen for `-herdzPreviewDialog`: `/cost`'s dialog (recorded) until Esc, then the input box.
final class PreviewDialogScreen: Sendable {
    let open = Mutex(true)
    static let cost = """
    ✻ Brewed for 2s · done 11:15 PM
    ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔

      Settings  Status   Config   Usage   Stats

      Session
      Estimated cost:         $1.50
      Total duration (API):   2m 33s
      Total duration (wall):  4m 26s
      Total code changes:     0 lines added, 0 lines removed
      Usage by model:
      claude-haiku-5-5:       1.2k input, 123 output, 0 cache read, 0
                              cache write ($0.0002)
      claude-opus-5-5:        6.7k input, 11.3k output, 3.6m cache
                              read, 66.2k cache write ($1.50)

      Current session
      █                                                  2% used
      Resets 12am (Asia/Kuala_Lumpur)

      Current week (all models)
      ███████                                            14% used
      Resets Dec 9 at 1am (Asia/Kuala_Lumpur)

      ← → to switch tabs · Esc to close
    """
    static let input = ["", String(repeating: "─", count: 60), "❯\u{a0}", String(repeating: "─", count: 60), "  ? for shortcuts"].joined(separator: "\n")

    var screen: @Sendable (String) async throws -> String { { _ in self.open.withLock { $0 } ? Self.cost : Self.input } }
    var keys: @Sendable (String, [String]) async throws -> KeysOutcome {
        { _, k in if k == ["esc"] { self.open.withLock { $0 = false } }; return KeysOutcome() }
    }
}

/// A fake Mac screen for `-herdzPreviewQueued`: one message waits in Claude Code's queue while it works.
/// Keys go nowhere (the screenshot shows the bubble and the Send now confirmation, not their effect).
enum PreviewQueuedScreen {
    static let screen = [
        "  The most famous early example was the Pharos of Alexandria.",
        "❯\u{a0}after that, say bye",
        "  ⎿  Queued · ctrl+enter to send now",
        "",
        String(repeating: "─", count: 60),
        "❯\u{a0}Press up to edit queued messages",
        String(repeating: "─", count: 60),
        "  ? for shortcuts",
    ].joined(separator: "\n")
}

@MainActor
enum ChatPreviewData {
    nonisolated static let transcriptPath = "/preview.jsonl"

    static func model(blocked: Bool = true, slow: Bool = false, longPrompt: Bool = false, slash: Bool = false, attachments: Bool = false,
                      dialog: Bool = false, queued: Bool = false, suggestion: Bool = false, stale: Bool = false,
                      background: Bool = false, answers: Bool = false, stream: Bool = false, empty: Bool = false, working: Bool = false) -> ChatModel {
        let store = HerdrStore()
        func terminal(_ state: String) -> JSONValue {
            .object([
                "address": .string("t1"), "state": .string("live"), "turn": .int(3),
                // A whole second, like the listing's clock: the block began no later than the first listing.
                "status_ms": .int(Int64(Date().timeIntervalSince1970) * 1000),
                "labels": .object(["where": .string("acme-web / 1")]),
                "status": .object(["app": .string("claude-code"), "state": .string(state), "kind": .string("permission"), "msg": .string("approve Bash: rm -rf build")]),
                "foreground": .object(["pid": .int(42), "name": .string("claude"), "argv": .array([.string("claude")]), "cwd": .string("/r")]),
            ])
        }
        store.applySnapshot(seq: 1, terminals: [terminal(queued || stream || working ? "working" : blocked && !stale ? "blocked" : "idle")])
        // `-herdzPreviewStreamPrompts`: every 8 s Claude stops for 3 s on a prompt (the approve sheet opens and closes).
        if stream, ProcessInfo.processInfo.arguments.contains("-herdzPreviewStreamPrompts") {
            Task {
                var seq: UInt64 = 1
                while true {
                    try? await Task.sleep(for: .seconds(5)); seq += 1
                    store.applySnapshot(seq: seq, terminals: [terminal("blocked")])
                    try? await Task.sleep(for: .seconds(3)); seq += 1
                    store.applySnapshot(seq: seq, terminals: [terminal("working")])
                }
            }
        }
        let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: transcriptPath, updatedAt: nil)
        let runner = TranscriptGrepRunner(text: PreviewTranscriptSource.withImage)
        var deps = ChatDeps(
            locate: { _ in session },
            source: stream ? StreamingTranscriptSource() : slow ? PreviewTranscriptSource(text: PreviewTranscriptSource.long, delay: .seconds(1))
                : PreviewTranscriptSource(text: empty ? PreviewTranscriptSource.empty : longPrompt ? PreviewTranscriptSource.longPrompt
                                          : background ? PreviewTranscriptSource.withBackground
                                          : answers ? PreviewTranscriptSource.withAnswers : PreviewTranscriptSource.withImage),
            send: { _, _ in nil },
            stop: { _ in "" },
            approve: { _, _, _, _ in },
            files: FilePreviewDeps(source: FilePreviewData.Source(), runner: runner),
            // As on a device (`AppModel.chatDeps`): without it no subagent listing is taken, so no approval is named.
            runner: runner
        )
        if dialog {
            let mac = PreviewDialogScreen()
            deps.screen = mac.screen
            deps.composer = ComposerDeps(keys: mac.keys, status: { _ in LiveStatus(state: "idle", statusMs: 1) })
        }
        if queued {
            deps.screen = { _ in PreviewQueuedScreen.screen }
            deps.composer = ComposerDeps(keys: { _, _ in KeysOutcome() }, status: { _ in LiveStatus(state: "working", statusMs: 1) })
        }
        if suggestion {
            // Empty first, then the ghost text, as the Mac shows it after a turn. By time, not by read count:
            // the status strip's footer reads the same screen, and would use up the empty read.
            let start = ContinuousClock.now
            deps.screen = { _ in
                ContinuousClock.now - start < .seconds(1.8) ? PreviewDialogScreen.input
                    : PreviewDialogScreen.input.replacingOccurrences(of: "❯\u{a0}", with: "❯\u{a0}run the tests again")
            }
            deps.composer = ComposerDeps(keys: { _, _ in KeysOutcome() })
        }
        let model = ChatModel(terminalID: "t1", store: store, deps: deps)
        // Seeded through the real read (ruling 19), once the rows are up.
        if suggestion { Task { try? await Task.sleep(for: .seconds(1)); await model.lookForSuggestion() } }
        // Sent while working, so it waits in the queue (seeded through the real send, ruling 19), once the rows are up, like a real send.
        if queued { Task { try? await Task.sleep(for: .seconds(1.5)); model.draft = "after that, say bye"; await model.send() } }
        // Sent through the real send, then past the timeout (`-herdzPreviewStale`): one bubble with Retry and Remove.
        if stale {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                model.draft = "run the tests again please"
                await model.send()
                model.markStalePending(now: .now + .seconds(60))
            }
        }
        if slash { model.draft = "/co" }
        if attachments {
            for color in [UIColor.systemTeal, .systemOrange] {
                let png = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).pngData { c in
                    color.setFill(); c.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
                }
                model.attach(ComposerAttachment(id: UUID(), data: png, format: .png, thumbnail: png))
            }
        }
        if dialog { model.previewDialogCommand("/cost") }
        if !empty {
            model.previewRepo(RepoStatus(branch: "feat/retry", pullRequest: PullRequest(number: 112, state: "OPEN", url: "https://github.com/example/upglance/pull/112")))
        }
        // `-herdzPreviewDraft <text>`: something typed (`!git status` for bash mode).
        if let draft = PreviewScreen.argument(after: "-herdzPreviewDraft") { model.draft = draft }
        return model
    }

    /// The app model the chat reads the link from: connected, or reconnecting (`offline`).
    static func appModel(offline: Bool = false) -> AppModel {
        let suite = UserDefaults(suiteName: "preview")!
        let m = AppModel(configs: MacConfigStore(defaults: suite), defaults: suite)
        m.previewConnectionState = offline ? .reconnecting(attempt: 2, lastError: .unreachable) : .connected
        return m
    }
}

/// Holds one model across body re-evaluations (the app's body runs again on scene-phase changes).
struct ChatPreviewScreen: View {
    /// `-herdzPreviewIdle`: the agent is idle, so no approve sheet covers the chat.
    /// `-herdzPreviewSlow`: 600 messages over a link that takes 1 s per read.
    /// `-herdzPreviewLongPrompt`: the pending command runs over four lines.
    /// `-herdzPreviewSlash`: the draft is `/co`, so the slash list shows.
    /// `-herdzPreviewAttachments`: two pictures wait in the composer.
    /// `-herdzPreviewDialog`: `/cost`'s dialog is open on the Mac (with `-herdzPreviewDialogSheet`, its sheet too).
    /// `-herdzPreviewQueued`: Claude works and one message waits in its queue (`-herdzPreviewQueuedConfirm`: Send now asks).
    /// `-herdzPreviewSuggestion`: the Mac shows a prompt suggestion, so the placeholder carries it.
    /// `-herdzPreviewStale`: a sent message no record matched, so its bubble offers Retry and Remove.
    /// `-herdzPreviewStream`: Claude works and the transcript grows by a record every 0.7 s.
    /// `-herdzPreviewAnswers`: an answered question, an approved plan and a Bash denied with a note.
    /// `-herdzPreviewBackground`: one background command done, one still running (the toolbar's Activity sheet).
    /// `-herdzPreviewSubagents`: a foreground subagent asks to run a command (see `SubagentPreviewData`).
    /// `-herdzPreviewPrompt <kind>`: the approve sheet on one prompt kind (see `PromptPreviewData`).
    /// `-herdzPreviewEmpty`: no messages yet. `-herdzPreviewWorking`: Claude works (More offers Stop).
    /// `-herdzPreviewDraft <text>`: the input holds `text`. `-herdz.chatKeyRow YES`: the key row shows.
    /// `-herdzPreviewDictation recording|locked|transcribed|denied`: the mic's states (see `Composer`).
    @State private var model = PromptPreviewData.model() ?? (ProcessInfo.processInfo.arguments.contains("-herdzPreviewSubagents")
        ? SubagentPreviewData.model(blocked: !ProcessInfo.processInfo.arguments.contains("-herdzPreviewIdle"))
        : ChatPreviewData.model(
            blocked: !ProcessInfo.processInfo.arguments.contains("-herdzPreviewIdle"),
            slow: ProcessInfo.processInfo.arguments.contains("-herdzPreviewSlow"),
            longPrompt: ProcessInfo.processInfo.arguments.contains("-herdzPreviewLongPrompt"),
            slash: ProcessInfo.processInfo.arguments.contains("-herdzPreviewSlash"),
            attachments: ProcessInfo.processInfo.arguments.contains("-herdzPreviewAttachments"),
            dialog: ProcessInfo.processInfo.arguments.contains("-herdzPreviewDialog"),
            queued: ProcessInfo.processInfo.arguments.contains("-herdzPreviewQueued"),
            suggestion: ProcessInfo.processInfo.arguments.contains("-herdzPreviewSuggestion"),
            stale: ProcessInfo.processInfo.arguments.contains("-herdzPreviewStale"),
            background: ProcessInfo.processInfo.arguments.contains("-herdzPreviewBackground"),
            answers: ProcessInfo.processInfo.arguments.contains("-herdzPreviewAnswers"),
            stream: ProcessInfo.processInfo.arguments.contains("-herdzPreviewStream"),
            empty: ProcessInfo.processInfo.arguments.contains("-herdzPreviewEmpty"),
            working: ProcessInfo.processInfo.arguments.contains("-herdzPreviewWorking")))
    /// `-herdzPreviewOffline`: the link is reconnecting.
    @State private var app = ChatPreviewData.appModel(offline: ProcessInfo.processInfo.arguments.contains("-herdzPreviewOffline"))
    /// `-herdzPreviewImage`: the pasted image opens full screen once the chat has loaded.
    @State private var viewingImage = false
    /// `-herdzPreviewBack`: the chat is pushed, so the bar has its back button as on a device.
    @State private var pushed = true
    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-herdzPreviewBack") {
                NavigationStack { Text("Agents").navigationTitle("Agents").navigationDestination(isPresented: $pushed) { ChatView(model: model) } }
            } else {
                NavigationStack { ChatView(model: model) }
            }
        }
        .environment(app)
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-herdzPreviewImage") else { return }
                try? await Task.sleep(for: .seconds(1.5))
                viewingImage = true
            }
            .fullScreenCover(isPresented: $viewingImage) {
                PastedImageViewer(uuid: PreviewTranscriptSource.imageUUID, index: 0, count: 1, placeholder: nil, loader: model.pastedImages)
            }
    }
}

#Preview { NavigationStack { ChatView(model: ChatPreviewData.model()) }.environment(ChatPreviewData.appModel()).environment(Preferences()).preferredColorScheme(.dark) }
#endif
