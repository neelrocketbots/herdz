import Foundation

/// The tool call a permission prompt is for, and whose it is: the main agent's, or one subagent's.
///
/// A subagent's calls live in its own transcript, so when the main transcript only waits on an `Agent` /
/// `Task` call (or has no open call, for a background subagent), the prompt may be a subagent's. It is
/// named only when that is certain: exactly one unfinished subagent, written to recently, has exactly one
/// open call, and that call is not itself a subagent launch. Anything else stays unknown, and the approve
/// sheet offers only No.
public struct ApprovalTarget: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case main
        case subagent(id: String, description: String?)
    }

    public var call: ToolCall
    public var source: Source

    public init(call: ToolCall, source: Source) { self.call = call; self.source = source }

    /// A subagent counts only if it wrote to its transcript at most this long before the terminal
    /// became blocked: older open calls are leftovers (a crash), not the prompt on screen.
    public static let freshness: Int64 = 120

    /// - Parameters:
    ///   - main: the main transcript.
    ///   - subagents: the session's subagents, with the transcripts of the unfinished ones read.
    ///   - blockedSinceMs: the terminal's `status_ms` while it is blocked (Mac clock); nil when unknown.
    ///   - backgroundPrompts: true when a background subagent's prompt blocks the terminal while the main
    ///     transcript has no open call (Task 0, `SubagentApproval.backgroundPromptsBlockTerminal`).
    public static func resolve(main: Transcript, subagents: [SubagentState], blockedSinceMs: UInt64?,
                               backgroundPrompts: Bool) -> ApprovalTarget? {
        if let call = main.pendingToolUse { return ApprovalTarget(call: call, source: .main) }
        let open = main.openToolCalls
        // Any open main call that isn't a subagent launch could be what is being asked about.
        guard open.allSatisfy({ Transcript.subagentTools.contains($0.name) }) else { return nil }
        if open.isEmpty, !backgroundPrompts { return nil }
        guard let blockedSinceMs else { return nil }
        let since = Int64(blockedSinceMs / 1000) - freshness
        let live = subagents.filter { $0.phase != .done && $0.modified >= since }
        // An unread live subagent might be the one asking.
        guard live.allSatisfy({ $0.transcript != nil }) else { return nil }
        let asking = live.filter { !($0.transcript?.openToolCalls.isEmpty ?? true) }
        guard asking.count == 1, let agent = asking.first, let calls = agent.transcript?.openToolCalls,
              calls.count == 1, let call = calls.first, !Transcript.subagentTools.contains(call.name) else { return nil }
        return ApprovalTarget(call: call, source: .subagent(id: agent.id, description: agent.meta?.description))
    }
}

/// Settled by the Task 0 spike (`research/spikes-plan3c.md`).
public enum SubagentApproval {
    /// Whether a background subagent's permission prompt blocks the main terminal while the main
    /// transcript has no open call. Claude 2.1.337 launches every subagent async, so this is true.
    public static let backgroundPromptsBlockTerminal = true
}
