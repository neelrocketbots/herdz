
import Testing
@testable import HerdieCore

private func permission(_ name: String) throws -> (PromptCard, PromptScreen) {
    let screen = try promptScreen(name)
    let call = try promptCall("Bash", #"{"command":"touch x.txt"}"#)
    let card = PromptCard.make(statusKind: "permission", msg: "approve Bash: touch x.txt",
                               target: ApprovalTarget(call: call, source: .main), isReading: false, screen: screen)
    return (card, screen)
}

private func question(_ json: String) throws -> PromptCard {
    .question(try #require(QuestionSet(call: try promptCall("AskUserQuestion", json))))
}

private func plan(_ screen: PromptScreen) throws -> PromptCard {
    .plan(try #require(PlanPrompt(call: try promptCall("ExitPlanMode", PromptJSON.plan), screen: screen)))
}

@Test func allowWithNoteTabsThenTypes() throws {
    let (card, screen) = try permission("bash-perm2")
    let steps = try #require(PromptSteps.make(.allowWithNote("then reply done"), card: card, screen: screen))
    #expect(steps.map(\.input) == [.keys(["tab"]), .text("then reply done")])
    #expect(screen.satisfies(steps[0].check))
    #expect(try promptScreen("bash-perm-tab-yes").satisfies(steps[1].check))
    #expect(!screen.satisfies(steps[1].check))                       // not amending yet: no text
    #expect(try promptScreen("edit-perm-tab").satisfies(steps[1].check))
}

@Test func allowNoteNeedsTheUntouchedYesRow() throws {
    let (card, _) = try permission("bash-perm2")
    let steps = try #require(PromptSteps.make(.allowWithNote("x"), card: card, screen: try promptScreen("bash-perm2")))
    // The Mac moved on (already amending, or another prompt): the first check fails, so nothing goes.
    #expect(!(try promptScreen("bash-perm-tab-yes").satisfies(steps[0].check)))
    #expect(!(try promptScreen("plan-approval").satisfies(steps[0].check)))
    #expect(!(try promptScreen("write-after1").satisfies(steps[0].check)))
}

@Test func denyWithNoteWalksDownToNo() throws {
    let (card, screen) = try permission("bash-perm2")
    let steps = try #require(PromptSteps.make(.denyWithNote("use ls instead"), card: card, screen: screen))
    #expect(steps.map(\.input) == [.keys(["down"]), .keys(["down"]), .keys(["down"]), .keys(["tab"]), .text("use ls instead")])
    #expect(steps[0].check == .all([.amendable, .highlighted(1)]))
    #expect(steps[2].check == .highlighted(3))
    #expect(steps[3].check == .all([.amendable, .highlighted(4), .row(4, "No", prefix: false)]))
    #expect(try promptScreen("bash-perm-tab-no").satisfies(steps[4].check))
    // No Enter, and no digit, is ever pressed on the rows it passes.
    #expect(!steps.contains { if case .keys(let k) = $0.input { k.contains("enter") || k.contains { Int($0) != nil } } else { false } })
}

@Test func denyWithNoteOnWriteStopsAtRowThree() throws {
    let (card, screen) = try permission("write-perm")
    let steps = try #require(PromptSteps.make(.denyWithNote("x"), card: card, screen: screen))
    #expect(steps.map(\.input) == [.keys(["down"]), .keys(["down"]), .keys(["tab"]), .text("x")])
    // The footer still offers Tab on the No row; once it's gone the Mac has moved on.
    #expect(try promptScreen("v339-write-down2").satisfies(steps[2].check))
    #expect(!(try promptScreen("v339-write-amend-no").satisfies(steps[2].check)))
}

@Test func noNotesWhereTheScreenOffersNone() throws {
    let (card, screen) = try permission("webfetch-perm")
    #expect(PromptSteps.make(.allowWithNote("x"), card: card, screen: screen) == nil)
    #expect(PromptSteps.make(.denyWithNote("x"), card: card, screen: screen) == nil)
    #expect(PromptSteps.make(.allowWithNote(" \n"), card: try permission("bash-perm2").0, screen: try promptScreen("bash-perm2")) == nil)
}

@Test func approvePlanPressesTheManualRow() throws {
    let screen = try promptScreen("plan-approval")
    let card = try plan(screen)
    let steps = try #require(PromptSteps.make(.approvePlan, card: card, screen: screen))
    #expect(steps == [PromptStep(check: .row(2, PlanPrompt.approveLabel, prefix: true), input: .keys(["2"]))])
    #expect(screen.satisfies(steps[0].check))
    let auto = try #require(PromptSteps.make(.approvePlanAuto, card: card, screen: screen))
    #expect(auto == [PromptStep(check: .row(1, PlanPrompt.autoLabel, prefix: true), input: .keys(["1"]))])
}

@Test func revisePlanFocusesThenTypes() throws {
    let screen = try promptScreen("plan-approval")
    let steps = try #require(PromptSteps.make(.revisePlan("Add a test step"), card: try plan(screen), screen: screen))
    #expect(steps.map(\.input) == [.keys(["3"]), .text("Add a test step")])
    #expect(screen.satisfies(steps[0].check))
    #expect(!screen.satisfies(steps[1].check))
    #expect(try promptScreen("plan-approval-3").satisfies(steps[1].check))
    // A digit pressed with the cursor already on the text row would be typed into it.
    #expect(!(try promptScreen("plan-approval-3").satisfies(steps[0].check)))
}

@Test func cancelIsEscapeWithoutARead() throws {
    let esc = [PromptStep(check: .noRead, input: .keys(["esc"]))]
    #expect(PromptSteps.make(.cancel, card: try question(PromptJSON.colour), screen: nil) == esc)
    #expect(PromptSteps.make(.cancel, card: .fallback(lines: [], canCancel: true), screen: nil) == esc)
    #expect(PromptSteps.make(.cancel, card: .fallback(lines: [], canCancel: false), screen: nil) == nil)
    #expect(PromptSteps.make(.cancel, card: .reading, screen: nil) == nil)
}

@Test func singleQuestionOptionIsOneDigit() throws {
    let steps = try #require(PromptSteps.make(.answer([.option(2)]), card: try question(PromptJSON.colour), screen: nil))
    #expect(steps.map(\.input) == [.keys(["2"])])
    #expect(try promptScreen("ask-single").satisfies(steps[0].check))
    #expect(!(try promptScreen("ask-multi-q-step2").satisfies(steps[0].check)))   // another question
}

@Test func singleQuestionOtherFocusesThenTypes() throws {
    let steps = try #require(PromptSteps.make(.answer([.other("Purple")]), card: try question(PromptJSON.colour), screen: nil))
    #expect(steps.map(\.input) == [.keys(["4"]), .text("Purple")])
    #expect(try promptScreen("ask-single").satisfies(steps[0].check))
    #expect(try promptScreen("ask-single-other").satisfies(steps[1].check))
    #expect(!(try promptScreen("ask-single").satisfies(steps[1].check)))
    #expect(!(try promptScreen("ask-single-other").satisfies(steps[0].check)))        // cursor already on the text row
}

@Test func chatAboutThisIsTheFirstQuestionsLastRow() throws {
    let screen = try promptScreen("ask-single")
    let steps = try #require(PromptSteps.make(.chatAboutQuestion, card: try question(PromptJSON.colour), screen: screen))
    #expect(steps.map(\.input) == [.keys(["5"])])
    #expect(screen.satisfies(steps[0].check))
}

@Test func chatAboutThisIsOfferedOnlyWhereTheScreenHasTheRow() throws {
    // 2.1.339+ has no "Chat about this" row: offering it could only fail ("Nothing was sent").
    let card = try question(PromptJSON.colour)
    #expect(PromptSteps.make(.chatAboutQuestion, card: card, screen: nil) == nil)
    let without = try Fixture.text("prompt-ask-single.txt").replacingOccurrences(of: "  5. Chat about this", with: "")
    #expect(PromptSteps.make(.chatAboutQuestion, card: card, screen: PromptScreen.parse(without)) == nil)
    // Another question's screen with a row 5 of that name doesn't count.
    let other = try Fixture.text("prompt-ask-single.txt").replacingOccurrences(of: "Which colour?", with: "Which size?")
    #expect(PromptSteps.make(.chatAboutQuestion, card: card, screen: PromptScreen.parse(other)) == nil)
}

@Test func threeQuestionsThenReview() throws {
    let steps = try #require(PromptSteps.make(.answer([.option(1), .option(2), .option(2)]),
                                              card: try question(PromptJSON.threeQuestions), screen: nil))
    #expect(steps.map(\.input) == [.keys(["1"]), .keys(["2"]), .keys(["2"]), .keys(["1"])])
    #expect(try promptScreen("ask-multi-q").satisfies(steps[0].check))
    #expect(try promptScreen("ask-multi-q-step2").satisfies(steps[1].check))
    #expect(!(try promptScreen("ask-multi-q").satisfies(steps[1].check)))
    #expect(try promptScreen("ask-multi-q-submit").satisfies(steps[3].check))
    // The review must show these answers: a different pick on the Mac stops the Submit.
    let other = try #require(PromptSteps.make(.answer([.option(2), .option(2), .option(2)]),
                                              card: try question(PromptJSON.threeQuestions), screen: nil))
    #expect(!(try promptScreen("ask-multi-q-submit").satisfies(other[3].check)))
}

@Test func multiSelectTogglesInOrderThenRightThenSubmit() throws {
    let steps = try #require(PromptSteps.make(.answer([.multi([3, 1], other: nil)]), card: try question(PromptJSON.toppings), screen: try promptScreen("ask-multiselect")))
    #expect(steps.map(\.input) == [.keys(["1"]), .keys(["3"]), .keys(["right"]), .keys(["1"])])
    #expect(try promptScreen("ask-multiselect").satisfies(steps[0].check))
    #expect(!(try promptScreen("ask-multiselect-toggled").satisfies(steps[0].check)))   // already toggled on the Mac
    #expect(try promptScreen("ask-multiselect-toggled").satisfies(steps[2].check))
    #expect(try promptScreen("ask-multiselect-submittab").satisfies(steps[3].check))
}

@Test func multiSelectTextIsCheckedBeforeSubmit() throws {
    let steps = try #require(PromptSteps.make(.answer([.multi([2], other: "mush")]), card: try question(PromptJSON.toppings), screen: try promptScreen("ask-multiselect")))
    #expect(steps.map(\.input) == [.keys(["2"]), .keys(["5"]), .keys(["m", "u", "s", "h"]), .keys(["down"]), .keys(["enter"]), .keys(["1"])])
    #expect(try promptScreen("ask-multiselect").satisfies(steps[0].check))
    // After typing: row 5 reads `[✔] mush`, Ham still checked, cursor on the text row.
    let typed = try promptScreen("ask-multiselect-typing-keys")
    #expect(!typed.satisfies(steps[2].check))                      // text already there: nothing more is typed
    #expect(typed.satisfies(steps[3].check))
    // Before typing, the row is empty and the cursor is not on Submit.
    #expect(!(try promptScreen("ask-multiselect-onsubmit").satisfies(steps[2].check)))
    #expect(!(try promptScreen("ask-multiselect-onsubmit").satisfies(steps[4].check)))   // that screen's text row is empty
    #expect(!(try promptScreen("ask-multiselect-typing-keys").satisfies(steps[4].check))) // cursor still on the text row
    // Text that can't be typed key by key is refused before any key.
    #expect(PromptSteps.make(.answer([.multi([2], other: "Mush!")]), card: try question(PromptJSON.toppings), screen: try promptScreen("ask-multiselect")) == nil)
}

@Test func actionsMustFitTheCard() throws {
    let (card, screen) = try permission("bash-perm2")
    #expect(PromptSteps.make(.approvePlan, card: card, screen: screen) == nil)
    #expect(PromptSteps.make(.answer([.option(1)]), card: card, screen: screen) == nil)
    #expect(PromptSteps.make(.answer([.option(9)]), card: try question(PromptJSON.colour), screen: nil) == nil)
    #expect(PromptSteps.make(.approvePlan, card: try plan(PromptScreen()), screen: PromptScreen()) == nil)   // no row on screen
}

private let mixedJSON = #"{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"a"},{"label":"Green","description":"b"}]},{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"a"},{"label":"Ham","description":"b"}]}]}"#

@Test func mixedQuestionsOnTheV339Screens() throws {
    let card = try question(mixedJSON)
    let steps = try #require(PromptSteps.make(.answer([.other("Purple"), .multi([1], other: nil)]), card: card, screen: nil))
    #expect(steps.map(\.input) == [.keys(["3"]), .text("Purple"), .keys(["1"]), .keys(["right"]), .keys(["1"])])
    #expect(try promptScreen("v339-mixed-q1").satisfies(steps[0].check))
    #expect(try promptScreen("v339-mixed-q1-other").satisfies(steps[1].check))
    #expect(try promptScreen("v339-mixed-q2").satisfies(steps[2].check))
    #expect(try promptScreen("v339-mixed-q2-toggled").satisfies(steps[3].check))
    #expect(!(try promptScreen("v339-mixed-q2").satisfies(steps[3].check)))
    // The 2.1.339 review page lists answers by header.
    #expect(try promptScreen("v339-mixed-review").satisfies(steps[4].check))
    let other = try #require(PromptSteps.make(.answer([.other("Purple"), .multi([2], other: nil)]), card: card, screen: nil))
    #expect(!(try promptScreen("v339-mixed-review").satisfies(other[4].check)))
}

private let toppingsFirst = #"{"questions":[{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"a"},{"label":"Ham","description":"b"}]},{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red","description":"a"},{"label":"Green","description":"b"}]}]}"#

@Test func typedTextInAMultiSelectFollowsTheV339Screens() throws {
    let steps = try #require(PromptSteps.make(.answer([.multi([], other: "mush"), .option(1)]), card: try question(toppingsFirst), screen: nil))
    #expect(steps.map(\.input) == [.keys(["3"]), .keys(["m", "u", "s", "h"]), .keys(["down"]), .keys(["enter"]), .keys(["1"]), .keys(["1"])])
    #expect(try promptScreen("v339-multi-text-focus").satisfies(steps[1].check))     // row checked, cursor still on row 1
    #expect(!(try promptScreen("v339-multi-text-typed").satisfies(steps[1].check)))  // already typed
    #expect(!(try promptScreen("v339-multi-text-onsubmit").satisfies(steps[1].check)))
    // The next question counts only once the Mac shows it, with the previous tab answered.
    #expect(try promptScreen("v339-multi-text-next").satisfies(steps[4].check))
    #expect(!(try promptScreen("v339-multi-text-onsubmit").satisfies(steps[4].check)))
    var unticked = try promptScreen("v339-multi-text-next")
    unticked.tabs[0].answered = false
    #expect(!unticked.satisfies(steps[4].check))
    // The review lists both answers by header.
    #expect(try promptScreen("v339-review-multi-text").satisfies(steps[5].check))
    #expect(!(try promptScreen("v339-mixed-review").satisfies(steps[5].check)))
    #expect(!(try promptScreen("v339-multi-text-focus").satisfies(steps[2].check)))  // nothing typed yet
    #expect(try promptScreen("v339-multi-text-typed").satisfies(steps[2].check))
    #expect(try promptScreen("v339-multi-text-onsubmit").satisfies(steps[3].check))
    #expect(!(try promptScreen("v339-multi-text-typed").satisfies(steps[3].check)))  // cursor still on the text row
}

@Test func stepsCarryTheirAnswerIndex() throws {
    let steps = try #require(PromptSteps.make(.answer([.other("Purple"), .multi([1], other: nil)]), card: try question(mixedJSON), screen: nil))
    #expect(steps.map(\.answer) == [0, 0, 1, 1, 2])      // the last one is the review, after both answers
    #expect(PromptSteps.make(.approvePlan, card: try plan(try promptScreen("plan-approval")), screen: try promptScreen("plan-approval"))?.first?.answer == 0)
}

@Test func nextQuestionNeedsThePreviousTabAnswered() throws {
    let steps = try #require(PromptSteps.make(.answer([.option(1), .option(2), .option(2)]), card: try question(PromptJSON.threeQuestions), screen: nil))
    var s = try promptScreen("ask-multi-q-step2")
    #expect(s.satisfies(steps[1].check))
    s.tabs[0].answered = false
    #expect(!s.satisfies(steps[1].check))
}

private let lonePicks = #"{"questions":[{"question":"Which toppings?","header":"Toppings","multiSelect":true,"options":[{"label":"Cheese","description":"a"},{"label":"Ham","description":"b"}]}]}"#

// 2.1.339: a lone multiSelect has no tab bar and no review page; Enter on its Submit row submits.
@Test func loneMultiSelectOnV339SubmitsFromItsOwnRow() throws {
    let start = try promptScreen("v339-single-multi")
    let steps = try #require(PromptSteps.make(.answer([.multi([1], other: nil)]), card: try question(lonePicks), screen: start))
    #expect(steps.map(\.input) == [.keys(["1"]), .keys(["right"]), .keys(["enter"])])
    #expect(start.satisfies(steps[0].check))
    #expect(try promptScreen("v339-single-multi-toggled").satisfies(steps[1].check))
    #expect(try promptScreen("v339-single-multi-onsubmit").satisfies(steps[2].check))
    #expect(!(try promptScreen("v339-single-multi-toggled").satisfies(steps[2].check)))   // cursor not on Submit yet
    #expect(steps.map(\.answer) == [0, 0, 0])
}

@Test func loneMultiSelectTextOnV339SubmitsFromItsOwnRow() throws {
    let start = try promptScreen("v339-single-multi")
    let steps = try #require(PromptSteps.make(.answer([.multi([2], other: "mush")]), card: try question(lonePicks), screen: start))
    #expect(steps.map(\.input) == [.keys(["2"]), .keys(["3"]), .keys(["m", "u", "s", "h"]), .keys(["down"]), .keys(["enter"])])
    #expect(try promptScreen("v339-single-multi-text-focus").satisfies(steps[2].check))
    #expect(try promptScreen("v339-single-multi-text-typed").satisfies(steps[3].check))
    #expect(try promptScreen("v339-single-multi-text-onsubmit").satisfies(steps[4].check))
    #expect(!(try promptScreen("v339-single-multi-text-typed").satisfies(steps[4].check)))
}

@Test func loneMultiSelectWithATabBarStillReviews() throws {
    let steps = try #require(PromptSteps.make(.answer([.multi([1], other: nil)]), card: try question(PromptJSON.toppings),
                                              screen: try promptScreen("ask-multiselect")))
    #expect(steps.map(\.input) == [.keys(["1"]), .keys(["right"]), .keys(["1"])])
}

@Test func loneMultiSelectNeedsAScreen() throws {
    #expect(PromptSteps.make(.answer([.multi([1], other: nil)]), card: try question(PromptJSON.toppings), screen: nil) == nil)
    #expect(PromptSteps.make(.answer([.multi([1], other: nil)]), card: try question(PromptJSON.toppings), screen: PromptScreen()) == nil)
}

@Test func directSubmitNeedsTheQuestionOnScreen() throws {
    // No tab bar, but another question's screen: not the lone multiSelect asked about.
    let elsewhere = try promptScreen("ask-single")
    var bare = elsewhere
    bare.tabs = []
    #expect(PromptSteps.make(.answer([.multi([1], other: nil)]), card: try question(lonePicks), screen: bare) == nil)
}

@Test func anUnparseableScreenFailsTheDigitSteps() throws {
    let blank = PromptScreen()
    let plan = try plan(try promptScreen("plan-approval"))
    let revise = try #require(PromptSteps.make(.revisePlan("x"), card: plan, screen: blank))
    #expect(!blank.satisfies(revise[0].check))
    let other = try #require(PromptSteps.make(.answer([.other("Purple")]), card: try question(PromptJSON.colour), screen: nil))
    #expect(!blank.satisfies(other[0].check))
}
