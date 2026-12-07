import Foundation

/// Which card a blocked prompt gets. Three signals, each optional: the status message's shape, the named call's
/// tool, and hc's `kind`. Every signal present must agree; anything else is unknown, and unknown is never answered.
public enum PromptKind: Equatable, Sendable {
    case permission, plan, question, unknown

    public static func classify(statusKind: String?, msg: String?, tool: String?) -> PromptKind {
        let m = msg?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let byMessage: PromptKind? = m == "approve plan" ? .plan
            : m.hasPrefix("answer:") ? .question
            : m.hasPrefix("approve ") ? .permission
            : nil
        let byTool: PromptKind? = switch tool {
        case nil: nil
        case "ExitPlanMode": .plan
        case "AskUserQuestion": .question
        default: .permission
        }
        let hints = [byMessage, byTool].compactMap { $0 }
        var kind = hints.first
        guard hints.allSatisfy({ $0 == kind }) else { return .unknown }
        switch statusKind {
        case nil:
            break
        case "question":
            guard kind == nil || kind == .question else { return .unknown }
            kind = .question
        case "permission":
            // hc reports plans as permission prompts too.
            guard kind != .question else { return .unknown }
            kind = kind ?? .permission
        default:
            return .unknown
        }
        return kind ?? .unknown
    }

    /// Esc is verified to reject (never to allow, write a rule or change modes) on every permission, plan and
    /// question prompt. Any other prompt may give Esc another meaning, so it gets no keys at all.
    public static func escapeIsSafe(statusKind: String?, msg: String?) -> Bool {
        switch statusKind {
        case "permission", "question": return true
        case nil:
            let m = msg?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return m.hasPrefix("approve ") || m.hasPrefix("answer:")
        default: return false
        }
    }
}
