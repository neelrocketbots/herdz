import Foundation

/// Whether a permission prompt can take a note (Tab amend). Only from the untouched prompt: `Tab to amend` in the
/// footer, the cursor on row 1, and row 1 exactly `Yes`. Deny also needs a row that reads exactly `No`.
public struct PermissionNotes: Equatable, Sendable {
    public var allow: Bool
    public var deny: Bool
    public init(allow: Bool, deny: Bool) { self.allow = allow; self.deny = deny }

    public init(screen: PromptScreen?) {
        guard let s = screen, s.offersAmend, s.highlighted == 1, s.row(1)?.label == "Yes" else {
            self.init(allow: false, deny: false); return
        }
        self.init(allow: true, deny: s.noRow != nil)
    }
}

/// What the prompt sheet shows for the blocked prompt.
public enum PromptCard: Equatable, Sendable {
    /// hc reports a prompt; Claude Code hasn't written its call yet.
    case reading
    case permission(ApprovalPrompt, notes: PermissionNotes)
    case plan(PlanPrompt)
    case question(QuestionSet)
    /// Not answerable here: the screen and Open Terminal, and Esc only when `canCancel`.
    case fallback(lines: [String], canCancel: Bool)

    /// - Parameters:
    ///   - noOpenCall: `UnwrittenCall.noOpenCall` for transcripts read fresh. Only with it, once reading gives up,
    ///     does a call-less permission prompt get a screen-bound card (`UnwrittenCall`) instead of the fallback.
    ///   - planFile: a plan's file (`planFilePath`) as read now, for that call; nil while unread.
    public static func make(statusKind: String?, msg: String?, target: ApprovalTarget?, isReading: Bool,
                            screen: PromptScreen?, noOpenCall: Bool = false, planFile: String? = nil) -> PromptCard {
        let kind = PromptKind.classify(statusKind: statusKind, msg: msg, tool: target?.call.name)
        let fallback = PromptCard.fallback(lines: screen?.lines ?? [],
                                           canCancel: PromptKind.escapeIsSafe(statusKind: statusKind, msg: msg))
        guard kind != .unknown else { return fallback }
        guard let call = target?.call else {
            if isReading { return .reading }
            if noOpenCall, let screen, let unwritten = UnwrittenCall(statusKind: statusKind, msg: msg)?.bound(to: screen),
               unwritten.isStandardPrompt(screen, cursorOnYes: true) {
                return .permission(ApprovalPrompt(unwritten: unwritten, screen: screen), notes: PermissionNotes(screen: screen))
            }
            return fallback
        }
        switch kind {
        case .permission: return .permission(ApprovalPrompt(pending: call), notes: PermissionNotes(screen: screen))
        case .plan: return PlanPrompt(call: call, screen: screen, fileText: planFile).map(PromptCard.plan) ?? fallback
        case .question: return QuestionSet(call: call).map(PromptCard.question) ?? fallback
        case .unknown: return fallback
        }
    }

    public var isFallback: Bool { if case .fallback = self { true } else { false } }

    /// The call-less prompt a screen-bound permission card is for; nil for every other card.
    public var unwritten: UnwrittenCall? {
        if case .permission(let prompt, _) = self { prompt.unwritten } else { nil }
    }

    /// The plan file `action` must find unchanged before each key: every plan answer but Reject (Esc), which approves
    /// nothing. Nil for other cards and for a plan without a file.
    public func planBinding(for action: PromptAction) -> PlanBinding? {
        guard case .plan(let plan) = self else { return nil }
        switch action {
        case .approvePlan, .approvePlanAuto, .revisePlan: return plan.binding
        default: return nil
        }
    }

    /// The `kind` hc must report while this card's keys go; nil: the fallback's, which the caller knows.
    public var statusKind: String? {
        switch self {
        case .permission, .plan: "permission"
        case .question: "question"
        case .reading, .fallback: nil
        }
    }

    /// What the tap guard re-arms on: the card without the fallback's live screen lines (they change with
    /// spinners and timers, and re-arming on each would keep the buttons off).
    public var armingKey: PromptCard {
        if case .fallback(_, let canCancel) = self { return .fallback(lines: [], canCancel: canCancel) }
        return self
    }
}
