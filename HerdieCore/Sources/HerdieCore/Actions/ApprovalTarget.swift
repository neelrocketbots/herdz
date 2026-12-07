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
    ///   - blockedSinceMs: the terminal's `status_ms` while it is blocked (Mac clock); nil or 0 when unknown.
    ///   - listedAtSec: when `subagents` was listed (Mac clock, seconds). A listing from before the block
    ///     began can't show who is asking, so nil or earlier than the block start means unknown.
    ///   - statusMsg: the terminal's status message. When it reads `approve <Tool>: ...`, the resolved call
    ///     must be a `<Tool>` call; otherwise it is unknown. Nil or any other shape skips the check.
    ///   - backgroundPrompts: true when a background subagent's prompt blocks the terminal while the main
    ///     transcript has no open call (Task 0, `SubagentApproval.backgroundPromptsBlockTerminal`). The main
    ///     call is then named only when no live subagent has an open call.
    ///
    /// Known limit: a subagent that crashed less than `freshness` before the block, leaving an open call,
    /// still counts as live, so it can be named by mistake (or make the answer unknown).
    public static func resolve(main: Transcript, subagents: [SubagentState], blockedSinceMs: UInt64?,
                               listedAtSec: Int?, statusMsg: String?, backgroundPrompts: Bool) -> ApprovalTarget? {
        let mainCall = main.pendingToolUse
        if let mainCall, !backgroundPrompts {
            return matches(statusMsg, mainCall) ? ApprovalTarget(call: mainCall, source: .main) : nil
        }
        let open = main.openToolCalls
        // Any open main call that isn't a subagent launch could be what is being asked about.
        guard mainCall != nil || open.allSatisfy({ Transcript.subagentTools.contains($0.name) }) else { return nil }
        if mainCall == nil, open.isEmpty, !backgroundPrompts { return nil }
        guard let blockedSinceMs, blockedSinceMs > 0, let listedAtSec else { return nil }
        let blockStart = Int64((blockedSinceMs + 999) / 1000)
        guard Int64(listedAtSec) >= blockStart else { return nil }
        let live = subagents.filter { $0.phase != .done && $0.modified >= blockStart - freshness }
        // An unread live subagent might be the one asking.
        guard live.allSatisfy({ $0.transcript != nil }) else { return nil }
        let asking = live.filter { !($0.transcript?.openToolCalls.isEmpty ?? true) }
        if let mainCall {
            guard asking.isEmpty, matches(statusMsg, mainCall) else { return nil }
            return ApprovalTarget(call: mainCall, source: .main)
        }
        guard asking.count == 1, let agent = asking.first, let calls = agent.transcript?.openToolCalls,
              calls.count == 1, let call = calls.first, !Transcript.subagentTools.contains(call.name),
              matches(statusMsg, call) else { return nil }
        return ApprovalTarget(call: call, source: .subagent(id: agent.id, description: agent.meta?.description))
    }

    /// `approve <Tool>: ...` names the tool being asked about; true when `call` is that tool or the
    /// message is nil or not of that shape.
    static func matches(_ statusMsg: String?, _ call: ToolCall) -> Bool {
        guard let msg = statusMsg?.trimmingCharacters(in: .whitespaces), msg.hasPrefix("approve "),
              let colon = msg.firstIndex(of: ":") else { return true }
        let tool = msg[msg.index(msg.startIndex, offsetBy: 8)..<colon].trimmingCharacters(in: .whitespaces)
        guard !tool.isEmpty, !tool.contains(where: \.isWhitespace) else { return true }
        return call.name == tool
    }
}

/// Settled by the Task 0 spike (`research/spikes-plan3c.md`).
public enum SubagentApproval {
    /// Whether a background subagent's permission prompt blocks the main terminal while the main
    /// transcript has no open call. Claude 2.1.337 launches every subagent async, so this is true.
    public static let backgroundPromptsBlockTerminal = true
}
