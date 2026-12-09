import Testing
@testable import HerdieCore

private func set(_ json: String) throws -> QuestionSet? { QuestionSet(call: try promptCall("AskUserQuestion", json)) }

@Test func questionSetReadsTheToolInput() throws {
    let one = try #require(try set(PromptJSON.colour))
    #expect(one.questions.count == 1)
    #expect(one.questions[0].header == "Colour")
    #expect(one.questions[0].options.map(\.label) == ["Red", "Green", "Blue"])
    #expect(one.questions[0].options[0].description == "A warm, bold colour.")
    #expect(one.questions[0].otherRow == 4 && one.questions[0].chatRow == 5)
    #expect(!one.hasReview)
    #expect(try set(PromptJSON.threeQuestions)?.hasReview == true)
    #expect(try set(PromptJSON.toppings)?.hasReview == true)          // a lone multiSelect has a review page too
    #expect(try set(PromptJSON.toppings)?.questions[0].multiSelect == true)
}

@Test func questionSetRefusesWhatItCantDrive() throws {
    #expect(QuestionSet(call: try promptCall("Bash", PromptJSON.colour)) == nil)
    #expect(try set(#"{"questions":[]}"#) == nil)
    let q = #"{"question":"Q?","header":"H","options":[{"label":"A"}]}"#
    #expect(try set(#"{"questions":[\#(Array(repeating: q, count: 5).joined(separator: ","))]}"#) == nil)
    let eight = (1...8).map { #"{"label":"L\#($0)"}"# }.joined(separator: ",")
    #expect(try set(#"{"questions":[{"question":"Q?","options":[\#(eight)]}]}"#) == nil)
    #expect(try set(#"{"questions":[{"question":"Same?","options":[{"label":"A"}]},{"question":"Same ?","options":[{"label":"B"}]}]}"#) == nil)
    #expect(try set(#"{"questions":[{"question":"Q?","options":[{"label":"A"}]}],"herdie_truncated":true}"#) == nil)
}

@Test func answersAreValidatedPerQuestion() throws {
    let one = try #require(try set(PromptJSON.colour))
    #expect(one.isValid([.option(2)]))
    #expect(!one.isValid([.option(4)]))
    #expect(one.isValid([.other("Purple")]))
    #expect(!one.isValid([.other("  ")]))
    #expect(!one.isValid([.multi([1], other: nil)]))
    #expect(!one.isValid([]))
    let toppings = try #require(try set(PromptJSON.toppings))
    #expect(toppings.isValid([.multi([1, 3], other: nil)]))
    #expect(toppings.isValid([.multi([], other: "mush")]))
    #expect(!toppings.isValid([.multi([], other: nil)]))            // nothing picked: never submitted
    #expect(!toppings.isValid([.multi([5], other: nil)]))
    #expect(!toppings.isValid([.multi([1], other: "Mush!")]))       // can't be typed key by key
    #expect(!toppings.isValid([.multi([1], other: "a ")]))          // agrees with TypedKeys
    #expect(toppings.isValid([.multi([1], other: "a")]))
}

@Test func reviewLinesMatchClaudeCode() throws {
    let toppings = try #require(try set(PromptJSON.toppings))
    #expect(toppings.reviewLines([.multi([3, 1], other: nil)]) == [ReviewLine(question: "Which toppings?", answer: "Cheese, Olives", header: "Toppings")])
    #expect(toppings.reviewLines([.multi([2], other: "mush")]) == [ReviewLine(question: "Which toppings?", answer: "Ham, mush", header: "Toppings")])
    let three = try #require(try set(PromptJSON.threeQuestions))
    #expect(three.reviewLines([.option(1), .other("Medium"), .option(2)]).map(\.answer) == ["Red", "Medium", "Pear"])
}

@Test func noteNewlinesBecomeSpaces() {
    #expect(PromptText.singleLine("use ls\n\n  instead ") == "use ls instead")
    #expect(PromptText.singleLine(" \n ") == "")
}

@Test func typedKeysFollowWhatHcTypes() {
    #expect(TypedKeys.names(for: "mush 2") == ["m", "u", "s", "h", "space", "2"])
    #expect(TypedKeys.names(for: "a.b-c/d,e'f") == ["a", ".", "b", "-", "c", "/", "d", ",", "e", "'", "f"])
    // Bare uppercase types lowercase in hc; `shift+<letter>` types the capital, but only after the first key.
    #expect(TypedKeys.names(for: "aBc") == ["a", "shift+b", "c"])
    #expect(TypedKeys.names(for: "Abc") == nil)
    // The first key must be a lowercase letter: the cursor stays on row 1 until one is typed, so a digit may toggle.
    #expect(TypedKeys.names(for: "abc") == ["a", "b", "c"])
    #expect(TypedKeys.names(for: "a2-b") == ["a", "2", "-", "b"])
    #expect(TypedKeys.names(for: "2 slices") == nil)
    #expect(TypedKeys.names(for: "-x") == nil)
    #expect(TypedKeys.names(for: "'q'") == nil)
    #expect(TypedKeys.names(for: "a ") == nil)         // a trailing space is refused
    #expect(TypedKeys.names(for: "") == nil)
    #expect(TypedKeys.names(for: " a") == nil)         // a leading space after the row is chosen is unreliable
    #expect(TypedKeys.names(for: "why?") == nil)       // hc rejects `?`
    #expect(TypedKeys.names(for: "Mush!") == nil)
    #expect(TypedKeys.names(for: "é") == nil)
}

@Test func draftsBecomeAnswers() throws {
    let one = try #require(try set(PromptJSON.colour)).questions[0]
    var d = QuestionDraft()
    #expect(d.answer(for: one) == nil)
    d.pick = 2
    #expect(d.answer(for: one) == .option(2))
    d.other = "Purple\n"; d.usesOther = true
    #expect(d.answer(for: one) == .other("Purple"))
    let multi = try #require(try set(PromptJSON.toppings)).questions[0]
    var m = QuestionDraft()
    m.picks = [1, 3]
    #expect(m.answer(for: multi) == .multi([1, 3], other: nil))
    m.other = "mush"
    #expect(m.answer(for: multi) == .multi([1, 3], other: "mush"))
    m.other = "Mush"                                   // a capital first letter is lowercased, not refused
    #expect(m.answer(for: multi) == .multi([1, 3], other: "mush"))
    m.other = "Mush!"
    #expect(m.answer(for: multi) == nil)
    m.other = "why?"
    #expect(m.answer(for: multi) == nil)
}

@Test func planRowsComeFromLabelsNotPositions() throws {
    let call = try promptCall("ExitPlanMode", PromptJSON.plan, id: "toolu_plan")
    let plan = try #require(PlanPrompt(call: call, screen: try promptScreen("plan-approval")))
    #expect(plan.markdown.hasPrefix("# Plan: create plan-out.txt"))
    #expect(plan.path == "/Users/me/.claude/plans/snug-leaping-micali.md")
    #expect(plan.approveRow == 2 && plan.autoRow == 1 && plan.reviseRow == 3)
    // Another build orders them differently: the rows follow the labels.
    let reordered = PromptScreen.parse(" ❯ 1. Yes, manually approve edits\n   2. Tell Claude what to change\n")
    let other = try #require(PlanPrompt(call: call, screen: reordered))
    #expect(other.approveRow == 1 && other.autoRow == nil && other.reviseRow == 2)
    #expect(PlanPrompt(call: call, screen: nil)?.approveRow == nil)
}

@Test func planWithoutTextIsNotAPlanCard() throws {
    #expect(PlanPrompt(call: try promptCall("ExitPlanMode", "{}"), screen: nil) == nil)
    #expect(PlanPrompt(call: try promptCall("Bash", PromptJSON.plan), screen: nil) == nil)
}

@Test func permissionNotesNeedTheUntouchedAmendablePrompt() throws {
    #expect(PermissionNotes(screen: try promptScreen("bash-perm2")) == PermissionNotes(allow: true, deny: true))
    #expect(PermissionNotes(screen: try promptScreen("write-perm")) == PermissionNotes(allow: true, deny: true))
    #expect(PermissionNotes(screen: try promptScreen("webfetch-perm")) == PermissionNotes(allow: false, deny: false))
    #expect(PermissionNotes(screen: try promptScreen("bash-perm-tab-yes")) == PermissionNotes(allow: false, deny: false))
    #expect(PermissionNotes(screen: nil) == PermissionNotes(allow: false, deny: false))
}

@Test func cardsByKind() throws {
    let bash = ApprovalTarget(call: try promptCall("Bash", #"{"command":"touch x.txt"}"#), source: .main)
    let plan = ApprovalTarget(call: try promptCall("ExitPlanMode", PromptJSON.plan), source: .main)
    let ask = ApprovalTarget(call: try promptCall("AskUserQuestion", PromptJSON.colour), source: .main)
    let screen = try promptScreen("bash-perm2")
    guard case .permission(_, let notes) = PromptCard.make(statusKind: "permission", msg: "approve Bash: touch x.txt",
                                                           target: bash, isReading: false, screen: screen) else {
        Issue.record("not a permission card"); return
    }
    #expect(notes.allow)
    if case .plan = PromptCard.make(statusKind: "permission", msg: "approve plan", target: plan, isReading: false, screen: nil) {} else { Issue.record("not a plan card") }
    if case .question = PromptCard.make(statusKind: "question", msg: "answer: Which colour?", target: ask, isReading: false, screen: nil) {} else { Issue.record("not a question card") }
    #expect(PromptCard.make(statusKind: "question", msg: "answer: Which colour?", target: nil, isReading: true, screen: nil) == .reading)
    // Known kind, no named call: the screen and Cancel (Esc), as Deny-only did before.
    #expect(PromptCard.make(statusKind: "permission", msg: "approve Bash: x", target: nil, isReading: false, screen: screen)
            == .fallback(lines: screen.lines, canCancel: true))
    // A broken question input falls back too.
    let broken = ApprovalTarget(call: try promptCall("AskUserQuestion", #"{"questions":[]}"#), source: .main)
    #expect(PromptCard.make(statusKind: "question", msg: "answer: Which colour?", target: broken, isReading: false, screen: nil) == .fallback(lines: [], canCancel: true))
}

@Test func unknownKindFallsBackWithoutCancel() throws {
    let screen = PromptScreen.parse(" Do you trust the files in this folder?\n ❯ 1. Yes, proceed\n   2. No, exit\n")
    let card = PromptCard.make(statusKind: "trust", msg: nil, target: nil, isReading: false, screen: screen)
    #expect(card == .fallback(lines: screen.lines, canCancel: false))
    #expect(card.statusKind == nil)
    #expect(card.armingKey == .fallback(lines: [], canCancel: false))
}



@Test func duplicateOptionLabelsAreRefused() throws {
    #expect(try set(#"{"questions":[{"question":"Q?","options":[{"label":"A"},{"label":"A"}]}]}"#) == nil)
    #expect(try set(#"{"questions":[{"question":"Q?","options":[{"label":"A"},{"label":" a "}]}]}"#) == nil)
}

@Test func toolContradictingTheMessageFallsBackWithCancel() throws {
    // The message says a permission prompt, the open call is the question tool: unknown kind would give no Cancel,
    // but the message shape alone is recognised, so Esc stays available.
    let ask = ApprovalTarget(call: try promptCall("AskUserQuestion", PromptJSON.colour), source: .main)
    let card = PromptCard.make(statusKind: "permission", msg: "approve Bash: ls", target: ask, isReading: false, screen: nil)
    #expect(card == .fallback(lines: [], canCancel: true))
}

@Test func planShowsThePlanFileOverTheStaleInput() throws {
    // Claude Edits the plan file and calls ExitPlanMode in parallel: `input.plan` is the text from before the Edit,
    // the Mac shows (and approves) the file.
    let call = try promptCall("ExitPlanMode", PromptJSON.plan, id: "toolu_plan")
    let file = "# Plan: create plan-out.txt\n\n## Steps\n1. Write `plan-out.txt`.\n2. Read it back.\n3. Delete it.\n"
    let plan = try #require(PlanPrompt(call: call, screen: nil, fileText: file))
    #expect(plan.markdown == file)
    #expect(plan.binding == PlanBinding(path: "/Users/me/.claude/plans/snug-leaping-micali.md", text: file))
    // Not read yet: the input stands in, and Approve stays bound to the file, which must then read the same.
    let unread = try #require(PlanPrompt(call: call, screen: nil))
    #expect(unread.markdown.hasPrefix("# Plan: create plan-out.txt"))
    #expect(unread.binding?.text == unread.markdown)
    // An empty file is no plan to show: the input stands in, still bound.
    #expect(PlanPrompt(call: call, screen: nil, fileText: "  \n")?.markdown == unread.markdown)
}

@Test func aPlanWithoutAFileIsBoundToNothing() throws {
    let call = try promptCall("ExitPlanMode", ##"{"plan":"# Plan\n1. a\n"}"##)
    let plan = try #require(PlanPrompt(call: call, screen: nil, fileText: "# Other"))
    #expect(plan.markdown == "# Plan\n1. a\n")
    #expect(plan.binding == nil)
}

@Test func planBindingMatchesOnlyTheShownText() {
    let b = PlanBinding(path: "/p.md", text: "# Plan\n1. a\n2. b")
    #expect(b.matches("# Plan\n1. a\n2. b\n"))
    #expect(b.matches("# Plan\r\n1. a  \r\n2. b\r\n\r\n"))
    #expect(!b.matches("# Plan\n1. a\n2. b\n3. c\n"))
    #expect(!b.matches("# Plan\n1. a\n"))
    #expect(!b.matches("# Plan\n1.  a\n2. b"))
}

@Test func onlyPlanActionsAreBoundToThePlanFile() throws {
    let call = try promptCall("ExitPlanMode", PromptJSON.plan, id: "toolu_plan")
    let card = PromptCard.plan(try #require(PlanPrompt(call: call, screen: nil, fileText: "# New")))
    let binding = PlanBinding(path: "/Users/me/.claude/plans/snug-leaping-micali.md", text: "# New")
    #expect(card.planBinding(for: .approvePlan) == binding)
    #expect(card.planBinding(for: .approvePlanAuto) == binding)
    #expect(card.planBinding(for: .revisePlan("x")) == binding)
    #expect(card.planBinding(for: .cancel) == nil)
    #expect(PromptCard.fallback(lines: [], canCancel: true).planBinding(for: .approvePlan) == nil)
}

@Test func theCardShowsTheFileTextItWasGiven() throws {
    let call = try promptCall("ExitPlanMode", PromptJSON.plan, id: "toolu_plan")
    let target = ApprovalTarget(call: call, source: .main)
    let card = PromptCard.make(statusKind: "permission", msg: "approve plan", target: target, isReading: false,
                               screen: nil, planFile: "# From the file")
    guard case .plan(let plan) = card else { Issue.record("not a plan: \(card)"); return }
    #expect(plan.markdown == "# From the file")
}

@Test func untypableTextSaysWhyInAFewWords() {
    #expect(TypedKeys.problem(in: "Mush") == nil)
    #expect(TypedKeys.problem(in: "mush and ham") == nil)
    #expect(TypedKeys.problem(in: "") == nil)
    #expect(TypedKeys.problem(in: "why?") == "Can’t type “?”")
    #expect(TypedKeys.problem(in: "Mush!") == "Can’t type “!”")
    #expect(TypedKeys.problem(in: "2 slices") == "Start with a letter")
    #expect(TypedKeys.problem(in: "café") == "Can’t type “é”")
}
