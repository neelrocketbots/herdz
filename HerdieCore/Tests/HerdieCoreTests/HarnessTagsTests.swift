import Testing
@testable import HerdieCore

@Test func harnessRecordsBecomeCommandsNoticesOrNothing() throws {
    let r = try Fixture.text("transcript-harness.jsonl").split(separator: "\n")
        .flatMap { TranscriptParser.parse(line: String($0)) }
    #expect(r == [
        .command(uuid: "h1#h0", text: "/clear"),
        .command(uuid: "h2#h0", text: "/review PR 108"),
        .command(uuid: "h5#h0", text: "! git status --short"),
        .notice(uuid: "h6#h0", title: "M README.md", detail: nil),
        .notice(uuid: "h7#h0", title: "Run tests · done", detail: "All 42 tests passed.", taskID: "bgq1"),
        .notice(uuid: "h8#h0", title: "Message from island-idle-drag", detail: "The build is green; waiting on review."),
        .user(uuid: "h10", text: "Fix the build", imageCount: 0),
        .user(uuid: "h11", text: "Note from my phone: ship it", imageCount: 0),
        .user(uuid: "h12", text: "<custom-thing>keep me</custom-thing>", imageCount: 0),
    ])
}

@Test func harnessItemsFoldIntoChatItems() throws {
    var t = Transcript()
    t.append(try Fixture.text("transcript-harness.jsonl").split(separator: "\n").flatMap { TranscriptParser.parse(line: String($0)) })
    #expect(t.items.first == .command(id: "h1#h0", text: "/clear"))
    #expect(t.items.contains(.notice(id: "h8#h0", title: "Message from island-idle-drag", detail: "The build is green; waiting on review.")))
}

@Test func mentioningATagInProseStaysText() {
    #expect(HarnessTags.classify("what does <command-name> do in the transcript?") == [.text("what does <command-name> do in the transcript?")])
    #expect(HarnessTags.classify("I saw <teammate-message> without an id") == [.text("I saw <teammate-message> without an id")])
    #expect(HarnessTags.classify("unclosed <system-reminder> here") == [.text("unclosed <system-reminder> here")])
}

@Test func shellOutputVariants() {
    #expect(HarnessTags.classify("<bash-stdout></bash-stdout><bash-stderr></bash-stderr>") == [.notice(title: "No output", detail: nil)])
    #expect(HarnessTags.classify("<bash-stdout></bash-stdout><bash-stderr>boom\n</bash-stderr>") == [.notice(title: "boom", detail: nil)])
    #expect(HarnessTags.classify("<bash-stdout>a</bash-stdout><bash-stderr>b</bash-stderr>") == [.notice(title: "a\nb", detail: nil)])
    // The first lines show at once; the rest opens.
    #expect(HarnessTags.classify("<bash-stdout>1\n2\n3\n4</bash-stdout><bash-stderr></bash-stderr>")
            == [.notice(title: "1\n2", detail: "1\n2\n3\n4")])
    let wide = String(repeating: "x", count: 300)
    #expect(HarnessTags.classify("<bash-stdout>\(wide)</bash-stdout>") == [.notice(title: wide, detail: wide)])
}

@Test func commandNameGetsOneSlashAndOptionalArgs() {
    #expect(HarnessTags.commandLine(name: "compact", args: nil) == "/compact")
    #expect(HarnessTags.commandLine(name: "/model", args: "  opus ") == "/model opus")
}

@Test func severalTaskNotificationsInOneRecord() {
    let one = "<task-notification><summary>A done</summary></task-notification>"
    let two = "<task-notification><summary>B done</summary><result>ok</result></task-notification>"
    #expect(HarnessTags.classify(one + "\n" + two) == [
        .notice(title: "A done", detail: nil),
        .notice(title: "B done", detail: "ok"),
    ])
}

@Test func envelopesAndRemindersAreStrippedAnywhere() {
    #expect(HarnessTags.clean("<hc from=\"t1\">a</hc> and <hc>b</hc>") == "a and b")
    #expect(HarnessTags.clean("<hcx>keep</hcx>") == "<hcx>keep</hcx>")
    #expect(HarnessTags.clean("one<system-reminder>x</system-reminder>\ntwo<system-reminder>y</system-reminder>") == "onetwo")
}

@Test func compactSummaryDropsReminders() {
    let line = #"{"type":"user","uuid":"c2","isCompactSummary":true,"message":{"content":"Summary:\n<system-reminder>\nTools used\n</system-reminder>\n1. Did things"}}"#
    #expect(TranscriptParser.parse(line: line) == [.compactSummary(uuid: "c2", text: "Summary:\n1. Did things")])
}

@Test(.timeLimit(.minutes(1))) func hugeUserTextWithRemindersClassifiesFast() {
    let big = String(repeating: "word ", count: 600_000)   // 3 MB
    let text = big + "<system-reminder>\nnoise\n</system-reminder>\n" + big
    let parts = HarnessTags.classify(text)   // a quadratic scan would blow the time limit
    guard case .text(let t) = parts.first else { Issue.record("not text"); return }
    #expect(!t.contains("system-reminder"))
}

@Test func commandOnlyWhenWholeTextIsCommandBlocks() {
    let typed = "<command-name>/review</command-name> is what I typed, then more prose"
    #expect(HarnessTags.classify(typed) == [.text(typed)])
}

@Test(.timeLimit(.minutes(1))) func manyUnclosedOpensScanQuickly() {
    let text = String(repeating: "<teammate-message teammate_id=\"a\" ", count: 2_000) + String(repeating: "x", count: 200_000)
    let parts = HarnessTags.classify(text)
    #expect(parts == [.text(text.trimmingCharacters(in: .whitespacesAndNewlines))])
}

@Test func anInterruptIsANoticeAndWhatFollowsKeepsItsOwnKind() {
    #expect(HarnessTags.classify("[Request interrupted by user]") == [.notice(title: "Interrupted", detail: nil)])
    // After Deny or Skip: the tool row already says it.
    #expect(HarnessTags.classify("[Request interrupted by user for tool use]") == [])
    #expect(HarnessTags.classify("[Request interrupted by user for tool use]\n\nuse ls") == [.text("use ls")])
    // A queued message taken with the interrupt lands in the same record.
    #expect(HarnessTags.classify("[Request interrupted by user]\n\n<hc from=\"t4\">after that, say bye</hc>")
            == [.notice(title: "Interrupted", detail: nil), .text("after that, say bye")])
    #expect(HarnessTags.classify("[Request interrupted by user]\n<bash-input>ls</bash-input>")
            == [.notice(title: "Interrupted", detail: nil), .command("! ls")])
    // Only at the start: quoting it is text.
    #expect(HarnessTags.classify("why [Request interrupted by user]?") == [.text("why [Request interrupted by user]?")])
}

@Test func anInterruptedRecordStillMatchesTheQueuedSend() {
    let line = #"{"type":"user","uuid":"u9","message":{"content":[{"type":"text","text":"[Request interrupted by user]\n"},{"type":"text","text":"after that, say bye"}]}}"#
    let records = TranscriptParser.parse(line: line)
    #expect(records == [.notice(uuid: "u9#h0", title: "Interrupted", detail: nil), .user(uuid: "u9", text: "after that, say bye", imageCount: 0)])
}

@Test func taskNoticesSayWhatFinishedAndHow() {
    func title(_ status: String, _ summary: String) -> String? {
        guard case .notice(let t, _, _)? = HarnessTags.classify(
            "<task-notification><task-id>b1</task-id><status>\(status)</status><summary>\(summary)</summary></task-notification>").first
        else { return nil }
        return t
    }
    #expect(title("completed", #"Background command "Run tests" completed (exit code 0)"#) == "Run tests · done")
    #expect(title("failed", #"Background command "Serve preview" failed with exit code 143"#) == "Serve preview · failed (exit 143)")
    #expect(title("killed", #"Background command "vite" was killed"#) == "vite · stopped")
    #expect(title("stopped", #"Background command "vite" was stopped"#) == "vite · stopped")
    #expect(title("completed", #"Agent "Run the tests" finished"#) == "Run the tests · done")
    #expect(title("completed", #"Background command "a &gt; b.log" completed (exit code 0)"#) == "a > b.log · done")
    // Anything else keeps its summary.
    #expect(title("completed", "Gate passed") == "Gate passed")
}

@Test func aDenyLeavesNoInterruptRow() {
    let line = #"{"type":"user","uuid":"u8","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    #expect(TranscriptParser.parse(line: line) == [])
}
