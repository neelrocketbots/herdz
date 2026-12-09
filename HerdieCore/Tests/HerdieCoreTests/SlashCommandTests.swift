import Testing
@testable import HerdieCore

private func cmd(_ name: String, _ summary: String = "", _ source: SlashCommand.Source = .user) -> SlashCommand {
    SlashCommand(name: name, summary: summary, source: source, opensDialog: false)
}

@Test func queryOnlyWhileTypingTheName() {
    #expect(SlashFilter.query(draft: "/") == "")
    #expect(SlashFilter.query(draft: "/Co") == "co")
    #expect(SlashFilter.query(draft: "/cost ") == nil)       // arguments now: hide the list
    #expect(SlashFilter.query(draft: "hi /cost") == nil)
    #expect(SlashFilter.query(draft: "/a\nb") == nil)
}

@Test func prefixBeatsSegmentBeatsContainsBeatsSummary() {
    let all = [cmd("compact"), cmd("ns:compose"), cmd("recompile"), cmd("zzz", "compare files"), cmd("cost")]
    #expect(SlashFilter.matches("comp", in: all).map(\.name) == ["compact", "ns:compose", "recompile", "zzz"])
}

@Test func segmentPrefixFindsNamespacedAndDashedNames() {
    let all = [cmd("superpowers:brainstorming"), cmd("pr-comments"), cmd("other")]
    #expect(SlashFilter.matches("brain", in: all).map(\.name) == ["superpowers:brainstorming"])
    #expect(SlashFilter.matches("comm", in: all).map(\.name) == ["pr-comments"])
}

@Test func emptyQueryListsCustomFirstThenBuiltins() {
    let all = [cmd("cost", "", .builtin), cmd("zeta", "", .plugin("p")), cmd("alpha", "", .project), cmd("mid", "", .user)]
    #expect(SlashFilter.matches("", in: all).map(\.name) == ["alpha", "mid", "zeta", "cost"])
}

@Test func builtinsIncludeTheDialogOnes() {
    let names = Set(BuiltinCommands.all.map(\.name))
    #expect(names.isSuperset(of: ["clear", "compact", "cost", "model", "resume", "status", "init", "review"]))
    #expect(BuiltinCommands.all.first { $0.name == "cost" }?.opensDialog == true)
    #expect(BuiltinCommands.all.first { $0.name == "compact" }?.opensDialog == false)
    #expect(BuiltinCommands.all.first { $0.name == "context" }?.opensDialog == false)
    let dialogs = Set(BuiltinCommands.all.filter(\.opensDialog).map(\.name))
    #expect(dialogs == ["cost", "status", "model", "resume", "help", "config", "usage", "permissions"])
    #expect(BuiltinCommands.all.allSatisfy { !$0.summary.isEmpty && $0.source == .builtin })
}

@Test func invocationAddsSlashAndSpace() {
    #expect(cmd("ns:hello").invocation == "/ns:hello ")
}

@Test func commandDraftsAreTypedLiterally() {
    #expect(DraftInput.isLiteral("!ls -la"))
    #expect(DraftInput.isLiteral("/compact"))
    #expect(DraftInput.isLiteral("!"))
    #expect(!DraftInput.isLiteral(""))                   // prose starts with a capital, as usual
    #expect(!DraftInput.isLiteral("fix the build"))
    #expect(!DraftInput.isLiteral("see /tmp and !x"))
}

@Test func dialogTitleIsTheSentCommand() {
    #expect(DialogTitle.command(sent: "/cost") == "/cost")
    #expect(DialogTitle.command(sent: " /model opus\n") == "/model")
    #expect(DialogTitle.command(sent: "fix the bug") == nil)
    #expect(DialogTitle.command(sent: "/") == nil)
}
