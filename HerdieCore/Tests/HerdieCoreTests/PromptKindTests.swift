import Testing
@testable import HerdieCore

@Test func kindFromStatusMessageAndTool() {
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: "ExitPlanMode") == .plan)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: nil) == .plan)
    #expect(PromptKind.classify(statusKind: "question", msg: "answer: Which colour? (Red · Green · Blue)", tool: "AskUserQuestion") == .question)
    #expect(PromptKind.classify(statusKind: "question", msg: nil, tool: nil) == .question)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash: touch x.txt", tool: "Bash") == .permission)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Fetch: https://example.com", tool: "WebFetch") == .permission)
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: "ExitPlanMode") == .plan)
    // Older hc sends no kind: the message and the tool decide.
    #expect(PromptKind.classify(statusKind: nil, msg: "approve plan", tool: nil) == .plan)
    #expect(PromptKind.classify(statusKind: nil, msg: "Wants to run rm -rf build", tool: "Bash") == .permission)
}

@Test func disagreeingSignalsAreUnknown() {
    #expect(PromptKind.classify(statusKind: "question", msg: "approve Bash: ls", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "answer: x", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: "AskUserQuestion") == .unknown)
}

@Test func unknownStatusKindIsUnknown() {
    #expect(PromptKind.classify(statusKind: "trust", msg: nil, tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "trust", msg: "approve Bash: ls", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: nil, msg: nil, tool: nil) == .unknown)
    #expect(!PromptKind.escapeIsSafe(statusKind: "trust", msg: nil))
    #expect(PromptKind.escapeIsSafe(statusKind: "question", msg: nil))
    #expect(PromptKind.escapeIsSafe(statusKind: "permission", msg: "approve plan"))
    #expect(PromptKind.escapeIsSafe(statusKind: nil, msg: "approve Bash: ls"))
    #expect(!PromptKind.escapeIsSafe(statusKind: nil, msg: "Do you trust this folder?"))
}
