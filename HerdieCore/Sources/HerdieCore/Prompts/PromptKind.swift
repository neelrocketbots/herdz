import Foundation

/// Which card a blocked prompt gets. It fails closed: only a recognised status-message shape yields a known kind.
/// hc's `kind` and the named call's tool may only corroborate it, never decide alone, and any contradiction is
/// unknown. Unknown is never answered, and gets no keys at all.
public enum PromptKind: Equatable, Sendable {
    case permission, plan, question, unknown

    /// - Parameters:
    ///   - statusKind: hc's `status.kind`.
    ///   - msg: hc's `status.msg`: `approve <Tool>: <detail>`, `approve plan` or `answer: <question> (…)`.
    ///   - tool: the name of the open call the prompt is bound to, if known.
    public static func classify(statusKind: String?, msg: String?, tool: String?) -> PromptKind {
        let kind: PromptKind
        let allowedKinds: Set<String>
        let allowedTools: (String) -> Bool
        guard let kind0 = shape(of: msg) else { return .unknown }
        switch kind0 {
        case .plan:
            kind = .plan; allowedKinds = ["permission"]; allowedTools = { $0 == "exitplanmode" }
        case .question:
            kind = .question; allowedKinds = ["question"]; allowedTools = { $0 == "askuserquestion" }
        case .permission:
            kind = .permission; allowedKinds = ["permission"]
            // The message names the tool as shown (Update for Edit), so only the plan and question tools clash.
            allowedTools = { $0 != "exitplanmode" && $0 != "askuserquestion" }
        case .unknown:
            return .unknown
        }
        if let statusKind = normalised(statusKind), !allowedKinds.contains(statusKind) { return .unknown }
        if let tool = normalised(tool), !allowedTools(tool) { return .unknown }
        return kind
    }

    /// Esc is verified to reject (never to allow, write a rule or change modes) on a permission, plan or question
    /// prompt. Any prompt that isn't confidently one of those may give Esc another meaning, so it gets no keys.
    public static func escapeIsSafe(statusKind: String?, msg: String?) -> Bool {
        classify(statusKind: statusKind, msg: msg, tool: nil) != .unknown
    }

    /// Trimmed and lowercased; empty is nil. The one place signals are normalised.
    private static func normalised(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !t.isEmpty else { return nil }
        return t
    }

    private static func shape(of msg: String?) -> PromptKind? {
        guard let m = normalised(msg) else { return nil }
        if m == "approve plan" { return .plan }
        if m.hasPrefix("answer:") {
            return m.dropFirst("answer:".count).contains(where: { !$0.isWhitespace }) ? .question : nil
        }
        // `approve <Tool>: <detail>`, the same shape ApprovalTarget.Prompt parses.
        guard m.hasPrefix("approve "), let colon = m.firstIndex(of: ":") else { return nil }
        let name = m[m.index(m.startIndex, offsetBy: 8)..<colon].trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !name.contains(where: \.isWhitespace) ? .permission : nil
    }
}
