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
    /// The answer (question index) this step belongs to; the review step after the last answer has index `count`.
    /// Lets the executor report "stopped after answering N of M".
    public var answer: Int
    public init(check: ScreenCheck, input: PromptInput, answer: Int = 0) {
        self.check = check; self.input = input; self.answer = answer
    }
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
        let steps = unbound(action, card: card, screen: screen)
        guard let call = card.unwritten else { return steps }
        return steps.map { bound($0, to: call) }
    }

    /// A screen-bound card's steps (no call to re-check, `UnwrittenCall`): each also needs the call's detail on
    /// screen, and row 1 still `Yes` wherever the step doesn't check row 1 itself (only the note typed after Tab on
    /// Yes does, as `amendYes`). Esc, which goes unread elsewhere, gets the same check.
    static func bound(_ steps: [PromptStep], to call: UnwrittenCall) -> [PromptStep] {
        steps.map { step in
            var checks: [ScreenCheck] = switch step.check {
            case .noRead: []
            case .all(let all): all
            default: [step.check]
            }
            let checksRowOne = checks.contains { if case .row(1, _, _) = $0 { true } else { false } }
            if !checksRowOne { checks.append(.row(1, "Yes", prefix: false)) }
            checks.append(.detail(call))
            return PromptStep(check: .all(checks), input: step.input, answer: step.answer)
        }
    }

    private static func unbound(_ action: PromptAction, card: PromptCard, screen: PromptScreen?) -> [PromptStep]? {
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
            steps.append(PromptStep(check: .all([.amendable, .highlighted(no), .row(no, "No", prefix: false)]), input: .keys(["tab"])))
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
            // A digit pressed with the cursor already on this text row would be typed into it.
            return [PromptStep(check: .all([label, .not(.highlighted(row))]), input: .keys(["\(row)"])),
                    PromptStep(check: .all([label, .highlighted(row)]), input: .text(text))]
        case (.answer(let answers), .question(let set)):
            return answerSteps(set, answers, screen: screen)
        case (.chatAboutQuestion, .question(let set)):
            let q = set.questions[0]
            let check = ScreenCheck.all([.question(q.question), .row(q.chatRow, Question.chatLabel, prefix: false)])
            // Offered only where the screen shows the row now: 2.1.339+ has none.
            guard !q.multiSelect, let screen, screen.satisfies(check) else { return nil }
            return [PromptStep(check: check, input: .keys(["\(q.chatRow)"]))]
        default:
            return nil
        }
    }

    static func answerSteps(_ set: QuestionSet, _ answers: [QuestionAnswer], screen: PromptScreen?) -> [PromptStep]? {
        guard set.isValid(answers) else { return nil }
        // A lone multiSelect lays out per build: 2.1.337 has a tab bar and a review page; 2.1.339 has neither, and Enter
        // on its own Submit row submits. The screen tells which, and must show this question: no screen, no steps.
        let lone = set.questions.count == 1 && set.questions[0].multiSelect
        var submitsDirectly = false
        if lone {
            guard let screen, screen.satisfies(.question(set.questions[0].question)) else { return nil }
            submitsDirectly = screen.tabs.isEmpty
        }
        var steps: [PromptStep] = []
        for (n, (q, a)) in zip(set.questions, answers).enumerated() {
            // The question is on screen, and (after the first) the tab before it shows as answered.
            var asked: [ScreenCheck] = [.question(q.question)]
            if n > 0 { asked.append(.tabAnswered(set.questions[n - 1].header)) }
            func step(_ extra: [ScreenCheck], _ input: PromptInput) {
                steps.append(PromptStep(check: .all(asked + extra), input: input, answer: n))
            }
            let otherRow = ScreenCheck.row(q.otherRow, otherLabel, prefix: true)
            // A digit pressed with the cursor already on the text row would be typed into it.
            let notOnOther = ScreenCheck.not(.highlighted(q.otherRow))
            switch a {
            case .option(let k):
                step([.row(k, q.options[k - 1].label, prefix: false)], .keys(["\(k)"]))
            case .other(let text):
                step([otherRow, notOnOther], .keys(["\(q.otherRow)"]))
                step([otherRow, .highlighted(q.otherRow)], .text(text))
            case .multi(let picks, let other):
                let rows = 1...q.otherRow
                var checked: Set<Int> = []
                for k in picks.sorted() {
                    step([.checked(checked, rows: rows), .row(k, q.options[k - 1].label, prefix: false)], .keys(["\(k)"]))
                    checked.insert(k)
                }
                if let other, let keys = TypedKeys.names(for: other) {
                    step([.checked(checked, rows: rows), otherRow, notOnOther], .keys(["\(q.otherRow)"]))
                    checked.insert(q.otherRow)
                    // Chosen but still empty: the cursor stays on row 1 until a character is typed, and it is not
                    // on Next / Submit.
                    step([.checked(checked, rows: rows), otherRow, .not(.onSubmitRow), notOnOther], .keys(keys))
                    step([.checked(checked, rows: rows), .typed(q.otherRow, other), .highlighted(q.otherRow)], .keys(["down"]))
                    step([.checked(checked, rows: rows), .typed(q.otherRow, other), .onSubmitRow], .keys(["enter"]))
                } else {
                    step([.checked(checked, rows: rows)], .keys(["right"]))
                    if submitsDirectly { step([.checked(checked, rows: rows), .onSubmitRow], .keys(["enter"])) }
                }
            }
        }
        if set.hasReview && !submitsDirectly {
            // 2.1.339's review page names each answer by its tab header, 2.1.337's by the question.
            steps.append(PromptStep(check: .all([.review(set.reviewLines(answers)), .row(1, Question.submitLabel, prefix: false)]),
                                    input: .keys(["1"]), answer: set.questions.count))
        }
        return steps
    }
}
