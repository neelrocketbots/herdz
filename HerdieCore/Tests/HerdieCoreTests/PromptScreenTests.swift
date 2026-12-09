import Testing
@testable import HerdieCore

// MARK: claude 2.1.337 screens (plan 4 spike)

@Test func permissionRowsCursorAndAmend() throws {
    let s = try promptScreen("bash-perm2")
    #expect(s.rows.map(\.number) == [1, 2, 3, 4])
    #expect(s.rows.map(\.label) == ["Yes", "Yes, and don’t ask again for: python3 *",
                                    "Yes, and switch to auto mode · auto mode handles these prompts for you", "No"])
    #expect(s.highlighted == 1)
    #expect(s.offersAmend)
    #expect(s.noRow == 4)
    #expect(s.question == nil && s.tabs.isEmpty && s.review == nil)
    #expect(s.lines.count <= PromptScreen.lineCount)
    #expect(s.lines.last?.contains("Esc to cancel") == true)
}

@Test func writeNoIsRowThreeAndWebFetchHasNoPlainNo() throws {
    #expect(try promptScreen("write-perm").noRow == 3)
    let fetch = try promptScreen("webfetch-perm")
    #expect(fetch.noRow == nil)                      // "No, and tell Claude what to do differently (esc)"
    #expect(!fetch.offersAmend)
}

@Test func amendingChangesTheLabelAndHidesTheHint() throws {
    let yes = try promptScreen("bash-perm-tab-yes")
    #expect(yes.row(1)?.label == "Yes, and tell Claude what to do next")
    #expect(!yes.offersAmend)
    let no = try promptScreen("bash-perm-tab-no")
    #expect(no.highlighted == 4)
    #expect(no.row(4)?.label == "No, and tell Claude what to do differently")
}

@Test func wrappedLabelKeepsItsFirstLine() throws {
    #expect(try promptScreen("bash-perm-outside").row(2)?.label == "Yes, allow reading from")
}

@Test func planOptionsAreTheBottomBlockNotThePlanSteps() throws {
    let s = try promptScreen("plan-approval")
    #expect(s.rows.map(\.label) == ["Yes, and use auto mode", "Yes, manually approve edits", "Tell Claude what to change"])
    #expect(s.highlighted == 1)
    #expect(try promptScreen("plan-approval-3").highlighted == 3)
}

@Test func singleQuestionHeaderAndRows() throws {
    let s = try promptScreen("ask-single")
    #expect(s.question == "Which colour?")
    #expect(s.tabs.isEmpty)
    #expect(s.rows.map(\.label) == ["Red", "Green", "Blue", "Type something.", "Chat about this"])
    #expect(try promptScreen("ask-single-other").highlighted == 4)
}

@Test func tabBarTracksAnsweredQuestions() throws {
    let first = try promptScreen("ask-multi-q")
    #expect(first.tabs == [.init(title: "Colour", answered: false), .init(title: "Size", answered: false), .init(title: "Fruit", answered: false)])
    #expect(first.question == "Which colour?")
    let second = try promptScreen("ask-multi-q-step2")
    #expect(second.tabs.map(\.answered) == [true, false, false])
    #expect(second.question == "Which size?")
}

@Test func reviewPageIsNotAQuestion() throws {
    let s = try promptScreen("ask-multi-q-submit")
    #expect(s.question == nil)
    #expect(s.review?.contains("→ Large") == true)
    #expect(s.rows.map(\.label) == ["Submit answers", "Cancel"])
}

@Test func multiSelectCheckboxesAndSubmitRow() throws {
    let s = try promptScreen("ask-multiselect")
    #expect(s.rows.map(\.checked) == [false, false, false, false, false, nil])
    #expect(s.row(5)?.label == "Type something")
    let toggled = try promptScreen("ask-multiselect-toggled")
    #expect(toggled.rows.compactMap { $0.checked == true ? $0.number : nil } == [1, 3])
    let onSubmit = try promptScreen("ask-multiselect-onsubmit")
    #expect(onSubmit.onSubmitRow)
    #expect(onSubmit.highlighted == nil)
    #expect(try promptScreen("ask-multiselect-typing-keys").row(5) == .init(number: 5, label: "mush", checked: true))
}

@Test func anIdleScreenHasNoRows() throws {
    let s = try promptScreen("write-after1")
    #expect(s.rows.isEmpty)
    #expect(s.highlighted == nil && !s.onSubmitRow)
    #expect(!s.lines.isEmpty)
}

@Test func checksReadTheScreen() throws {
    let toggled = try promptScreen("ask-multiselect-toggled")
    #expect(toggled.satisfies(.all([.question("Which toppings?"), .checked([1, 3], rows: 1...5), .highlighted(1)])))
    #expect(!toggled.satisfies(.checked([1], rows: 1...5)))
    #expect(!toggled.satisfies(.checked([1, 3], rows: 1...6)))    // row 6 has no checkbox
    #expect(try promptScreen("ask-multi-q-step2").satisfies(.question("Which  size?")))   // whitespace ignored
    #expect(try promptScreen("bash-perm2").satisfies(.all([.amendable, .row(1, "Yes", prefix: false)])))
    #expect(!(try promptScreen("bash-perm2").satisfies(.row(4, "No, and tell Claude", prefix: true))))
    #expect(try promptScreen("ask-multiselect-onsubmit").satisfies(.onSubmitRow))
}

@Test func reviewMustListEveryAnswerInOrder() throws {
    let s = try promptScreen("ask-multi-q-submit")
    let lines = [ReviewLine(question: "Which colour?", answer: "Red"), ReviewLine(question: "Which size?", answer: "Large"),
                 ReviewLine(question: "Which fruit?", answer: "Pear")]
    #expect(s.satisfies(.review(lines)))
    #expect(!s.satisfies(.review(Array(lines.reversed()))))
    #expect(!s.satisfies(.review([ReviewLine(question: "Which colour?", answer: "Blue")])))
    #expect(try promptScreen("ask-multiselect-submittab").satisfies(.review([ReviewLine(question: "Which toppings?", answer: "Cheese, Olives")])))
}

@Test func labelsMatchAcrossWrapsButNotShortStarts() {
    #expect(PromptScreen.labelMatches("Yes, and tell Claude", "Yes, and tell Claude what to do next", prefix: true))
    #expect(!PromptScreen.labelMatches("Yes", "Yes, manually approve edits", prefix: true))
    #expect(!PromptScreen.labelMatches("No, and tell Claude what to do differently", "No", prefix: false))
    #expect(!PromptScreen.labelMatches("Yes, and use auto mode", "Yes, manually approve edits", prefix: true))
    #expect(PromptScreen.labelMatches("Red", "Red", prefix: false))
}

@Test func typedTextKeepsItsSpaces() {
    var s = PromptScreen()
    s.rows = [.init(number: 3, label: "ab", checked: true)]
    #expect(!s.satisfies(.typed(3, "a b")))          // a lost space is a different answer
    s.rows = [.init(number: 3, label: "a b", checked: true)]
    #expect(s.satisfies(.typed(3, "a b")))
    s.rows = [.init(number: 3, label: "a b", checked: false)]
    #expect(!s.satisfies(.typed(3, "a b")))          // typed but unchecked: Claude drops it
}

// MARK: claude 2.1.339 screens (plan 5 spike): `Ask  Colour ✔   Toppings   Submit`, no rules, no Chat row

@Test func v339PermissionAmendFlow() throws {
    let s = try promptScreen("v339-write-perm")
    #expect(s.rows.map(\.number) == [1, 2, 3])
    #expect(s.noRow == 3 && s.highlighted == 1 && s.offersAmend)
    #expect(s.question == nil && s.tabs.isEmpty)
    let down = try promptScreen("v339-write-down2")
    #expect(down.highlighted == 3 && down.offersAmend && down.row(3)?.label == "No")
    let amend = try promptScreen("v339-write-amend-no")
    #expect(amend.highlighted == 3 && !amend.offersAmend)
    #expect(amend.row(3)?.label == "No, and tell Claude what to do differently")
}

@Test func v339TabBarMarksAnsweredWithATick() throws {
    let first = try promptScreen("v339-mixed-q1")
    #expect(first.tabs == [.init(title: "Colour", answered: false), .init(title: "Toppings", answered: false)])
    #expect(first.question == "Which colour?")
    #expect(first.rows.map(\.label) == ["Red", "Green", "Type something else"])
    #expect(first.highlighted == 1 && first.rows.allSatisfy { $0.checked == nil })
    #expect(try promptScreen("v339-mixed-q1-other").highlighted == 3)
    let second = try promptScreen("v339-mixed-q2")
    #expect(second.tabs == [.init(title: "Colour", answered: true), .init(title: "Toppings", answered: false)])
    #expect(second.question == "Which toppings?")
    let last = try promptScreen("v339-multi-text-next")       // multiSelect answered, single-select second
    #expect(last.tabs.map(\.answered) == [true, false])
    #expect(last.tabs.map(\.title) == ["Toppings", "Colour"])
}

@Test func v339SingleQuestionHeaderIsAskDotTitle() throws {
    let s = try promptScreen("v339-s5-start")
    #expect(s.tabs.isEmpty)
    #expect(s.question == "Which toppings?")
    #expect(s.rows.map(\.label) == ["Cheese", "Ham", "Type something else"])
}

@Test func v339MultiSelectTypeRowKeepsTheCursorUntilTyped() throws {
    let q2 = try promptScreen("v339-mixed-q2")
    #expect(q2.rows.map(\.checked) == [false, false, false])
    #expect(!q2.onSubmitRow && q2.highlighted == 1)
    let toggled = try promptScreen("v339-mixed-q2-toggled")
    #expect(toggled.satisfies(.all([.question("Which toppings?"), .checked([1], rows: 1...3), .highlighted(1)])))
    // chose the type row: it is checked at once, the cursor has not moved
    let focus = try promptScreen("v339-multi-text-focus")
    #expect(focus.highlighted == 1)
    #expect(focus.row(3) == .init(number: 3, label: "Type something else", checked: true))
    // after a character the cursor follows, and the row shows the text
    let typed = try promptScreen("v339-multi-text-typed")
    #expect(typed.highlighted == 3)
    #expect(typed.row(3) == .init(number: 3, label: "mush", checked: true))
    #expect(typed.satisfies(.typed(3, "mush")))
    #expect(try promptScreen("v339-s5-final").row(3)?.label == "a.,-'/7A")
}

@Test func v339NextRowTakesTheCursorLikeSubmit() throws {
    let s = try promptScreen("v339-multi-text-onsubmit")
    #expect(s.onSubmitRow && s.highlighted == nil)
    #expect(s.row(3) == .init(number: 3, label: "mush", checked: true))
    #expect(s.satisfies(.onSubmitRow))
}

@Test func v339ReviewListsHeaderColonAnswer() throws {
    let s = try promptScreen("v339-mixed-review")
    #expect(s.question == nil)
    #expect(s.tabs == [.init(title: "Colour", answered: true), .init(title: "Toppings", answered: true)])
    #expect(s.rows.map(\.label) == ["Submit answers", "Cancel"])
    #expect(s.highlighted == 1)
    let lines = [ReviewLine(question: "Which colour?", answer: "Purple", header: "Colour"),
                 ReviewLine(question: "Which toppings?", answer: "Cheese", header: "Toppings")]
    #expect(s.satisfies(.review(lines)))
    #expect(!s.satisfies(.review(Array(lines.reversed()))))
    #expect(!s.satisfies(.review([ReviewLine(question: "Which colour?", answer: "Red", header: "Colour")])))
    #expect(!s.satisfies(.review([ReviewLine(question: "Which colour?", answer: "Purp", header: "Colour")])))   // whole answer
}

@Test func theOneParserBacksAllowOnce() throws {
    #expect(PromptScreen.allowOnceKey(try Fixture.text("prompt-bash-perm2.txt")) == "1")
    #expect(PromptScreen.allowOnceKey(try Fixture.text("prompt-plan-approval.txt")) == "2")
    #expect(PromptScreen.allowOnceKey(try Fixture.text("prompt-bash-perm-tab-yes.txt")) == nil)
    #expect(PromptScreen.allowOnceKey(try Fixture.text("prompt-ask-single.txt")) == nil)
}

// MARK: fix round 1

@Test func allowOnceNeedsTheCursorOnAnUncheckedNumberedRow() throws {
    #expect(PromptScreen.allowOnceKey("❯ 1. [ ] Yes\n  2. No\n") == nil)               // a checkbox row is a question
    #expect(PromptScreen.allowOnceKey("  1. [ ] Yes\n  2. [ ] No\n❯    Submit\n") == nil)   // cursor not on a numbered row
    #expect(PromptScreen.allowOnceKey(try Fixture.text("prompt-v339-write-perm.txt")) == "1")
}

@Test func aSubmitCursorCountsOnlyRightBelowACheckboxRow() throws {
    // a numbered list, then unrelated text, then a stray `❯ Submit`
    #expect(PromptScreen.parse("  1. [ ] a\n  2. [ ] b\n\nsome notes\n❯ Submit\n").rows.isEmpty)
    #expect(PromptScreen.parse("  1. Yes\n  2. No\n❯ Submit\n").rows.isEmpty)            // no checkbox: not a multiSelect
    let ok = PromptScreen.parse("  1. [ ] a\n       about a\n  2. [ ] b\n❯    Next\n")
    #expect(ok.onSubmitRow && ok.rows.count == 2)
}

@Test func aTodoPreviewOrAskLineIsNotAQuestionHeader() {
    let rule = String(repeating: "─", count: 40)
    let preview = "\(rule)\n ☐ first task\n ☐ second task\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n"
    let s = PromptScreen.parse(preview)
    #expect(s.rows.count == 2 && s.question == nil && s.tabs.isEmpty)
    let ask = "Ask  nothing special here\n ❯ 1. Yes\n   2. No\n"
    let a = PromptScreen.parse(ask)
    #expect(a.question == nil && a.tabs.isEmpty)
}

@Test func reviewAnswersKeepTheirSpaces() {
    var s = PromptScreen()
    s.review = "x"
    s.reviewEntries = [.init(key: "Q", answer: "a b")]
    #expect(s.satisfies(.review([ReviewLine(question: "Q", answer: "a  b")])))
    #expect(!s.satisfies(.review([ReviewLine(question: "Q", answer: "ab")])))
}

@Test func reviewMatchesByTheNameItsLayoutUses() throws {
    let new = try promptScreen("v339-mixed-review")
    #expect(!new.satisfies(.review([ReviewLine(question: "Colour", answer: "Purple")])))             // 2.1.339 names the header
    let old = try promptScreen("ask-multi-q-submit")
    #expect(!old.satisfies(.review([ReviewLine(question: "Nope", answer: "Red", header: "Which colour?")])))
    #expect(old.satisfies(.review([ReviewLine(question: "Which colour?", answer: "Red", header: "Colour")])))
}
