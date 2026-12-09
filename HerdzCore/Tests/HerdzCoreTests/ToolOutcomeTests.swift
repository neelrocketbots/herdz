import Testing
@testable import HerdzCore

private func call(_ name: String, _ input: [String: JSONValue], result: String?, error: Bool = false) -> ToolCall {
    ToolCall(id: "c1", name: name, input: .object(input), result: result.map { ToolResult(text: $0, isError: error) })
}

private let denied = "The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file)."

@Test func aQuestionRowShowsTheAnswers() {
    let q: [String: JSONValue] = ["questions": .array([
        .object(["question": .string("Which colour?")]), .object(["question": .string("Which toppings?")]),
    ])]
    let answered = call("AskUserQuestion", q, result: #"User has answered your questions: "Which colour?"="Red", "Which toppings?"="Ham, Mushroom". You can now continue with the user's answers in mind."#)
    let s = ToolSummary(answered)
    #expect(s.title == "2 questions")
    #expect(s.outcome == "Which colour? → Red\nWhich toppings? → Ham, Mushroom")
    let one = call("AskUserQuestion", ["questions": .array([.object(["question": .string("Which colour?")])])], result: nil)
    #expect(ToolSummary(one).title == "Which colour?")
    #expect(ToolSummary(one).outcome == nil)
    #expect(ToolSummary(call("AskUserQuestion", q, result: denied, error: true)).outcome == "Skipped")
}

@Test func aPlanRowShowsItsTitleAndWhatYouSaid() {
    let plan: [String: JSONValue] = ["plan": .string("# Plan: create plan-out.txt\n\n## Steps\n1. Write it.")]
    #expect(ToolSummary(call("ExitPlanMode", plan, result: nil)).title == "Plan: create plan-out.txt")
    #expect(ToolSummary(call("ExitPlanMode", ["plan": .string("Just do it.")], result: nil)).title == "Plan")
    #expect(ToolSummary(call("ExitPlanMode", plan, result: "User has approved your plan. You can now start coding.")).outcome == "Approved")
    #expect(ToolSummary(call("ExitPlanMode", plan, result: denied + " To tell you how to proceed, the user said:\nName it d.txt\n\nNote: The user's next message may contain a correction.", error: true)).outcome
            == "Feedback: Name it d.txt")
    #expect(ToolSummary(call("ExitPlanMode", plan, result: denied, error: true)).outcome == "Not approved")
}

@Test func aDeniedCallShowsYourNote() {
    let bash: [String: JSONValue] = ["command": .string("find .")]
    #expect(ToolSummary(call("Bash", bash, result: denied + " To tell you how to proceed, the user said:\nUse ls instead\n\nNote: The user's next message may contain a correction or preference.", error: true)).outcome
            == "Denied: Use ls instead")
    #expect(ToolSummary(call("Bash", bash, result: denied, error: true)).outcome == "Denied")
    #expect(ToolSummary(call("Bash", bash, result: "exit 1", error: true)).outcome == nil)
    #expect(ToolSummary(call("Bash", bash, result: "ok")).outcome == nil)
}

@Test func answersAreFoundByTheirQuestionsInEveryWording() {
    let q: [String: JSONValue] = ["questions": .array([
        .object(["question": .string(#"Rename away from "Herdz": what name?"#)]), .object(["question": .string("How deep?")]),
    ])]
    let texts = [
        #"The user answered: "Rename away from "Herdz": what name?"="Check names first", "How deep?"="Full rename". Read the answers carefully — they may request clarification."#,
        #"Your questions have been answered: "Rename away from "Herdz": what name?"="Check names first", "How deep?"="Full rename". You can now continue with these answers in mind."#,
    ]
    for text in texts {
        #expect(ToolSummary(call("AskUserQuestion", q, result: text)).outcome
                == #"Rename away from "Herdz": what name? → Check names first"# + "\nHow deep? → Full rename")
    }
}

@Test func questionsPlansAndDeniedCallsInvolveYou() {
    #expect(ToolSummary.involvesYou(call("AskUserQuestion", [:], result: nil)))
    #expect(ToolSummary.involvesYou(call("ExitPlanMode", [:], result: nil)))
    #expect(ToolSummary.involvesYou(call("Bash", ["command": .string("rm x")], result: denied, error: true)))
    #expect(!ToolSummary.involvesYou(call("Bash", ["command": .string("ls")], result: "a\nb")))
    #expect(!ToolSummary.involvesYou(call("Bash", ["command": .string("false")], result: "exit 1", error: true)))
    #expect(!ToolSummary.involvesYou(call("Read", ["file_path": .string("/a/b.swift")], result: nil)))
}
