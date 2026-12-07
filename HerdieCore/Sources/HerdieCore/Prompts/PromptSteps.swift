import Foundation

/// How one step reaches the Mac.
public enum PromptInput: Equatable, Sendable {
    /// `terminal.keys`.
    case keys([String])
    /// `terminal.send` with `force` (types the text, then Enter): the only way to type while blocked.
    case text(String)
}

/// One key (or text) and what the screen must show right before it.
public struct PromptStep: Equatable, Sendable {
    public var check: ScreenCheck
    public var input: PromptInput
    public init(check: ScreenCheck, input: PromptInput) { self.check = check; self.input = input }
}

/// What a card's button asks for. Plain Allow and Deny stay on `AgentActions.approve`.
public enum PromptAction: Equatable, Sendable {
    case allowWithNote(String)
    case denyWithNote(String)
    case approvePlan
    /// Turns on auto mode for the rest of the session: the card confirms in words first.
    case approvePlanAuto
    case revisePlan(String)
    case answer([QuestionAnswer])
    case chatAboutQuestion
    /// Esc: Deny, Reject or Decline, whatever the kind.
    case cancel
}

/// The keys for an action on a card, each behind the screen check that must hold right before it. Nil when the
/// card or the screen doesn't offer the action: nothing is then pressed.
///
/// Rules (plan 5): digits only for rows matched by label; Tab only on the row it amends; Down only to reach No,
/// never Enter on a row passed; Enter only on a multiSelect's Submit / Next row; Right only after a multiSelect's
/// checks. No row that writes a permission rule or changes the mode is pressed, except the confirmed auto row.
public enum PromptSteps {
    public static let amendYes = "Yes, and tell Claude what to do next"
    public static let amendNo = "No, and tell Claude what to do differently"
    /// The free-text row, found by position; its wording differs per build ("Type something.", "... else").
    static let otherLabel = "Type something"
    public static let escape = [PromptStep(check: .noRead, input: .keys(["esc"]))]

    public static func make(_ action: PromptAction, card: PromptCard, screen: PromptScreen?) -> [PromptStep]? {
        switch (action, card) {
        case (.cancel, .fallback(_, let canCancel)):
            return canCancel ? escape : nil
        case (.cancel, .permission), (.cancel, .plan), (.cancel, .question):
            return escape
        case (.allowWithNote(let note), .permission(_, let notes)):
            let text = PromptText.singleLine(note)
            guard notes.allow, !text.isEmpty else { return nil }
            return [PromptStep(check: .all([.amendable, .highlighted(1), .row(1, "Yes", prefix: false)]), input: .keys(["tab"])),
                    PromptStep(check: .all([.highlighted(1), .row(1, amendYes, prefix: true)]), input: .text(text))]
        case (.denyWithNote(let note), .permission(_, let notes)):
            let text = PromptText.singleLine(note)
            guard notes.deny, !text.isEmpty, let no = screen?.noRow, no > 1 else { return nil }
            var steps = (1..<no).map { k in
                PromptStep(check: k == 1 ? .all([.amendable, .highlighted(1)]) : .highlighted(k), input: .keys(["down"]))
            }
            steps.append(PromptStep(check: .all([.highlighted(no), .row(no, "No", prefix: false)]), input: .keys(["tab"])))
            steps.append(PromptStep(check: .all([.highlighted(no), .row(no, amendNo, prefix: true)]), input: .text(text)))
            return steps
        case (.approvePlan, .plan(let plan)):
            return plan.approveRow.map { [PromptStep(check: .row($0, PlanPrompt.approveLabel, prefix: true), input: .keys(["\($0)"]))] }
        case (.approvePlanAuto, .plan(let plan)):
            return plan.autoRow.map { [PromptStep(check: .row($0, PlanPrompt.autoLabel, prefix: true), input: .keys(["\($0)"]))] }
        case (.revisePlan(let feedback), .plan(let plan)):
            let text = PromptText.singleLine(feedback)
            guard let row = plan.reviseRow, !text.isEmpty else { return nil }
            let label = ScreenCheck.row(row, PlanPrompt.reviseLabel, prefix: true)
            return [PromptStep(check: label, input: .keys(["\(row)"])),
                    PromptStep(check: .all([label, .highlighted(row)]), input: .text(text))]
        case (.answer(let answers), .question(let set)):
            return answerSteps(set, answers)
        case (.chatAboutQuestion, .question(let set)):
            let q = set.questions[0]
            guard !q.multiSelect else { return nil }
            return [PromptStep(check: .all([.question(q.question), .row(q.chatRow, Question.chatLabel, prefix: false)]),
                               input: .keys(["\(q.chatRow)"]))]
        default:
            return nil
        }
    }

    static func answerSteps(_ set: QuestionSet, _ answers: [QuestionAnswer]) -> [PromptStep]? {
        guard set.isValid(answers) else { return nil }
        var steps: [PromptStep] = []
        for (q, a) in zip(set.questions, answers) {
            let asked = ScreenCheck.question(q.question)
            let otherRow = ScreenCheck.row(q.otherRow, otherLabel, prefix: true)
            switch a {
            case .option(let k):
                steps.append(PromptStep(check: .all([asked, .row(k, q.options[k - 1].label, prefix: false)]), input: .keys(["\(k)"])))
            case .other(let text):
                steps.append(PromptStep(check: .all([asked, otherRow]), input: .keys(["\(q.otherRow)"])))
                steps.append(PromptStep(check: .all([asked, otherRow, .highlighted(q.otherRow)]), input: .text(text)))
            case .multi(let picks, let other):
                let rows = 1...q.otherRow
                var checked: Set<Int> = []
                for k in picks.sorted() {
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows), .row(k, q.options[k - 1].label, prefix: false)]),
                                            input: .keys(["\(k)"])))
                    checked.insert(k)
                }
                if let other, let keys = TypedKeys.names(for: other) {
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows), otherRow]), input: .keys(["\(q.otherRow)"])))
                    checked.insert(q.otherRow)
                    // The cursor stays on row 1 until a character is typed, so no highlight is required here.
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows)]), input: .keys(keys)))
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows), .typed(q.otherRow, other), .highlighted(q.otherRow)]),
                                            input: .keys(["down"])))
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows), .typed(q.otherRow, other), .onSubmitRow]),
                                            input: .keys(["enter"])))
                } else {
                    steps.append(PromptStep(check: .all([asked, .checked(checked, rows: rows)]), input: .keys(["right"])))
                }
            }
        }
        if set.hasReview {
            // 2.1.339's review page names each answer by its tab header, 2.1.337's by the question.
            let lines = zip(set.reviewLines(answers), set.questions).map {
                ReviewLine(question: $0.question, answer: $0.answer, header: $1.header)
            }
            steps.append(PromptStep(check: .all([.review(lines), .row(1, Question.submitLabel, prefix: false)]),
                                    input: .keys(["1"])))
        }
        return steps
    }
}
