import Foundation

/// The tool call a permission prompt is for, and whose it is: the main agent's, or one subagent's.
///
/// A wrong answer means the user approves a call they never saw, so a call is named only when it is
/// unambiguous among **all** open calls, read fresh:
/// - every open call in the main transcript and in each unfinished subagent's transcript is a candidate
///   (`Agent` / `Task` launches excluded), with no age window;
/// - every unfinished subagent must have been read at or after the block began;
/// - the status message narrows the candidates by the prompt's shape: `approve <Tool>: <detail>` by tool and
///   primary input, `answer: …` to `AskUserQuestion`, `approve plan` to `ExitPlanMode`;
/// - exactly one candidate must remain. Anything else stays unknown, and the approve sheet offers only No.
///
/// Spike fact (Task 0, `research/spikes-plan3c.md`): Claude 2.1.337 launches every subagent in the background,
/// and its permission prompt blocks the main terminal while the main transcript has no open call. So a
/// subagent's open call can be the only candidate, and `resolve` treats every open call alike.
public struct ApprovalTarget: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case main
        case subagent(id: String, description: String?)
    }

    public var call: ToolCall
    public var source: Source

    public init(call: ToolCall, source: Source) { self.call = call; self.source = source }

    /// - Parameters:
    ///   - main: the main transcript, read fresh by the caller.
    ///   - subagents: the session's subagents. Every one not `.done` must carry a transcript read at or after
    ///     the block began (`SubagentState.transcriptReadAtSec`, from `SubagentTracker` `.unfinished`).
    ///   - blockedSinceMs: the terminal's `status_ms` while it is blocked (Mac clock); nil or 0 when unknown.
    ///   - listedAtSec: when `subagents` was listed (Mac clock, seconds). A listing from before the block
    ///     began may miss the asking subagent, so nil or earlier than the block start means unknown.
    ///   - statusMsg: the terminal's status message. `approve <Tool>: <detail>` keeps only `<Tool>` calls
    ///     whose primary input matches `<detail>`; `answer: <question>` keeps only `AskUserQuestion` calls;
    ///     `approve plan` keeps only `ExitPlanMode` calls; nil or any other shape filters nothing.
    public static func resolve(main: Transcript, subagents: [SubagentState], blockedSinceMs: UInt64?,
                               listedAtSec: Int?, statusMsg: String?) -> ApprovalTarget? {
        guard let blockedSinceMs, blockedSinceMs > 0, let listedAtSec else { return nil }
        let blockStart = Int((blockedSinceMs + 999) / 1000)
        guard listedAtSec >= blockStart else { return nil }
        let live = subagents.filter { $0.phase != .done }
        // More than the tracker reads in one refresh: some can't have been read fresh.
        guard live.count <= SubagentTracker.metaBudget else { return nil }
        // A stale or missing read could hide the asker's open call.
        guard live.allSatisfy({ ($0.transcriptReadAtSec ?? .min) >= blockStart && $0.transcript != nil }) else { return nil }

        var candidates = main.openToolCalls.map { ApprovalTarget(call: $0, source: .main) }
        // A subagent launching its own subagent: the nested one's prompt can't be followed here.
        guard !live.contains(where: { $0.transcript?.openToolCalls.contains { Transcript.subagentTools.contains($0.name) } ?? false })
        else { return nil }
        for agent in live {
            let source = Source.subagent(id: agent.id, description: agent.meta?.description)
            candidates += (agent.transcript?.openToolCalls ?? []).map { ApprovalTarget(call: $0, source: source) }
        }
        candidates.removeAll { Transcript.subagentTools.contains($0.call.name) }
        let keep = narrowing(statusMsg)
        candidates.removeAll { !keep($0.call) }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Which calls the status message allows: `answer: <question>` keeps only `AskUserQuestion`, `approve plan`
    /// only `ExitPlanMode`, `approve <Tool>: <detail>` the matching `<Tool>` calls; any other shape keeps all.
    /// The shape rule is `PromptKind`'s.
    private static func narrowing(_ msg: String?) -> (ToolCall) -> Bool {
        switch PromptKind.shape(of: msg) {
        case .question: return { $0.name == "AskUserQuestion" }
        case .plan: return { $0.name == "ExitPlanMode" }
        case .permission:
            guard let prompt = Prompt(msg) else { return { _ in true } }
            return { prompt.matches($0) }
        default: return { _ in true }
        }
    }

#if DEBUG
    /// `resolve`, but says why it is nil: `ok` exactly when `resolve` names a call. Mirrors `resolve` guard for guard.
    public static func resolveTrace(main: Transcript, subagents: [SubagentState], blockedSinceMs: UInt64?,
                                    listedAtSec: Int?, statusMsg: String?) -> String {
        guard let blockedSinceMs, blockedSinceMs > 0 else { return "noStamp" }
        guard let listedAtSec else { return "noListedAt" }
        let blockStart = Int((blockedSinceMs + 999) / 1000)
        guard listedAtSec >= blockStart else { return "listedBeforeBlock(\(listedAtSec),\(blockStart))" }
        let live = subagents.filter { $0.phase != .done }
        guard live.count <= SubagentTracker.metaBudget else { return "tooManyLive" }
        if let stale = live.first(where: { !(($0.transcriptReadAtSec ?? .min) >= blockStart && $0.transcript != nil) }) {
            return "staleSubagent(\(stale.id))"
        }
        if live.contains(where: { $0.transcript?.openToolCalls.contains { Transcript.subagentTools.contains($0.name) } ?? false }) {
            return "nestedAgent"
        }
        var calls = main.openToolCalls
        for agent in live { calls += agent.transcript?.openToolCalls ?? [] }
        calls.removeAll { Transcript.subagentTools.contains($0.name) }
        let keep = narrowing(statusMsg)
        calls.removeAll { !keep($0) }
        return calls.count == 1 ? "ok" : "candidates(\(calls.count))"
    }
#endif

    /// A parsed `approve <Tool>: <detail>` status message.
    struct Prompt: Equatable {
        var tool: String
        /// Normalised, with a trailing `…` / `...` stripped; empty when there is none.
        var detail: String

        init?(_ msg: String?) {
            guard let msg = msg?.trimmingCharacters(in: .whitespacesAndNewlines), msg.hasPrefix("approve "),
                  let colon = msg.firstIndex(of: ":") else { return nil }
            let tool = msg[msg.index(msg.startIndex, offsetBy: 8)..<colon].trimmingCharacters(in: .whitespaces)
            guard !tool.isEmpty, !tool.contains(where: \.isWhitespace) else { return nil }
            var detail = ScreenText.collapseWhitespace(String(msg[msg.index(after: colon)...]))
            for suffix in ["…", "..."] where detail.hasSuffix(suffix) {
                detail = ScreenText.collapseWhitespace(String(detail.dropLast(suffix.count)))
                break
            }
            self.tool = tool; self.detail = detail
        }

        func matches(_ call: ToolCall) -> Bool {
            guard call.name == tool || Self.shownAs[tool]?.contains(call.name) == true else { return false }
            guard !detail.isEmpty else { return true }
            let inputs = Self.candidateInputs(call)
            // A known tool without its primary input can't match; another tool with no string input can't be ruled out.
            guard !inputs.isEmpty else { return Self.primaryKeys[call.name] == nil }
            return inputs.contains { input in
                let normalised = ScreenText.collapseWhitespace(input)
                return normalised == detail || normalised.hasPrefix(detail)
            }
        }

        /// Claude Code's prompt shows some tools under another name (plan 4 spike, claude 2.1.337).
        static let shownAs: [String: Set<String>] = ["Update": ["Edit", "MultiEdit"], "Fetch": ["WebFetch"]]

        static let primaryKeys: [String: String] = [
            "MultiEdit": "file_path",
            "Bash": "command", "Read": "file_path", "Edit": "file_path", "Write": "file_path",
            "WebFetch": "url", "Grep": "pattern", "Glob": "pattern", "WebSearch": "query",
        ]

        /// The inputs the status message may show: a known tool's primary input; for any other tool, every
        /// string input (which one the message shows is unknown).
        static func candidateInputs(_ call: ToolCall) -> [String] {
            if let key = primaryKeys[call.name] { return call.input[key]?.stringValue.map { [$0] } ?? [] }
            guard let object = call.input.objectValue else { return [] }
            return object.keys.sorted().compactMap { object[$0]?.stringValue }
        }
    }
}
