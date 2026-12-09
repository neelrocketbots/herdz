import Testing
@testable import HerdieCore

@Test func kindFromStatusMessageAndTool() {
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: "ExitPlanMode") == .plan)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: nil) == .plan)
    #expect(PromptKind.classify(statusKind: "question", msg: "answer: Which colour? (Red · Green · Blue)", tool: "AskUserQuestion") == .question)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash: touch x.txt", tool: "Bash") == .permission)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Fetch: https://example.com", tool: "WebFetch") == .permission)
    // Older hc sends no kind: the message and the tool decide.
    #expect(PromptKind.classify(statusKind: nil, msg: "approve plan", tool: nil) == .plan)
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
    #expect(PromptKind.escapeIsSafe(statusKind: "permission", msg: "approve plan"))
    #expect(PromptKind.escapeIsSafe(statusKind: nil, msg: "approve Bash: ls"))
    #expect(!PromptKind.escapeIsSafe(statusKind: nil, msg: "Do you trust this folder?"))
}

// Fix round 1: fail closed. Only a recognised msg shape yields a known kind; status kind and tool only corroborate.

@Test func permissionNeedsAnApproveMessage() {
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "Trust this folder?", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "Trust this folder?", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: nil, msg: nil, tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: nil, msg: "Wants to run rm -rf build", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: "ExitPlanMode") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: nil, tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: "Which colour?", tool: "AskUserQuestion") == .unknown)
}

@Test func aStrayToolOrKindContradictingTheMessageIsUnknown() {
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash: ls", tool: "ExitPlanMode") == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash: ls", tool: "AskUserQuestion") == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: "approve Bash: ls", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "trust", msg: "approve Bash: ls", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: "approve plan", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "answer: Which? (A · B)", tool: nil) == .unknown)
    #expect(PromptKind.classify(statusKind: "permission", msg: "answer: Which? (A · B)", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: "answer: Which? (A · B)", tool: "Bash") == .unknown)
    #expect(PromptKind.classify(statusKind: "question", msg: "answer: Which? (A · B)", tool: "ExitPlanMode") == .unknown)
    // A permission message for another tool than the call's name is normal (Update is Edit): only plan and question tools clash.
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Update: /r/a.txt", tool: "Edit") == .permission)
}

@Test func messageMatchingIgnoresCaseAndWhitespace() {
    #expect(PromptKind.classify(statusKind: "permission", msg: "  Approve Plan \n", tool: "ExitPlanMode") == .plan)
    #expect(PromptKind.classify(statusKind: "permission", msg: "APPROVE PLAN", tool: nil) == .plan)
    #expect(PromptKind.classify(statusKind: "permission", msg: " approve Bash: ls ", tool: "Bash") == .permission)
    #expect(PromptKind.classify(statusKind: nil, msg: "Approve Bash: ls", tool: nil) == .permission)
    #expect(PromptKind.classify(statusKind: "question", msg: "\nANSWER: Which? (A · B)", tool: nil) == .question)
    #expect(PromptKind.classify(statusKind: nil, msg: "answer: Which? (A · B)", tool: nil) == .question)
    #expect(PromptKind.classify(statusKind: nil, msg: "answer:", tool: nil) == .unknown)
}

@Test func anEmptyToolIsNoTool() {
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve Bash: ls", tool: "") == .permission)
    #expect(PromptKind.classify(statusKind: "permission", msg: "approve plan", tool: "") == .plan)
    #expect(PromptKind.classify(statusKind: "permission", msg: nil, tool: "") == .unknown)
}

@Test func escapeIsSafeOnlyWhenTheKindIsKnown() {
    #expect(!PromptKind.escapeIsSafe(statusKind: "permission", msg: nil))
    #expect(!PromptKind.escapeIsSafe(statusKind: "permission", msg: "Trust this folder?"))
    #expect(!PromptKind.escapeIsSafe(statusKind: "question", msg: nil))
    #expect(!PromptKind.escapeIsSafe(statusKind: "question", msg: "approve Bash: ls"))
    #expect(!PromptKind.escapeIsSafe(statusKind: "permission", msg: "answer: Which? (A · B)"))
    #expect(!PromptKind.escapeIsSafe(statusKind: nil, msg: "approve"))
    #expect(PromptKind.escapeIsSafe(statusKind: "question", msg: "answer: Which? (A · B)"))
    #expect(PromptKind.escapeIsSafe(statusKind: "permission", msg: "Approve plan"))
}

@Test func aPermissionWithoutHcsKindStillGetsItsCard() {
    // hc's `kind` is optional ("when the program said"); the msg shape decides, the call corroborates.
    #expect(PromptKind.classify(statusKind: nil, msg: "approve Bash: rm -rf build", tool: "Bash") == .permission)
    #expect(PromptKind.classify(statusKind: nil, msg: "approve Update: /r/a.swift", tool: "Edit") == .permission)
    // A free-text msg (not hc's shape) is never guessed at.
    #expect(PromptKind.classify(statusKind: nil, msg: "Wants to run rm -rf build", tool: "Bash") == .unknown)
}
