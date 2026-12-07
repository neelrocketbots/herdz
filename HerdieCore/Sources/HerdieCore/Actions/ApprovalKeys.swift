/// Claude Code 2.1.x permission prompt keys (spike 1, research/spikes-2026-12-07.md). The only place they live.
///
/// There is deliberately no "Yes, and don't ask again" decision: key 2 means different things on
/// different prompts (accept edits for the whole session vs. always allow a directory), so it cannot
/// be sent blind. For the same reason No is always `esc`, never a digit: the No option's number
/// varies between prompts.
public enum ApprovalDecision: Sendable, Hashable, CaseIterable { case yes, no }

public enum ApprovalKeys {
    public static func keys(for decision: ApprovalDecision) -> [String] {
        switch decision {
        // Only a fallback: AgentActions.approve reads the digit from the screen (PromptOptions.allowOnceKey).
        case .yes: ["1"]
        case .no: ["esc"]
        }
    }
}
