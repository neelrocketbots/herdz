import Testing
@testable import HerdieCore

private func records(_ name: String) throws -> [TranscriptRecord] {
    try Fixture.text(name).split(separator: "\n", omittingEmptySubsequences: true)
        .flatMap { TranscriptParser.parse(line: String($0)) }
}

@Test func parsesBasicTranscript() throws {
    let r = try records("transcript-basic.jsonl")
    #expect(r == [
        .user(uuid: "u1", text: "Add a README", imageCount: 0),
        .thinking(uuid: "a1#0", text: "Plan it."),
        .assistantText(uuid: "a1#1", text: "I'll write it."),
        .toolUse(id: "toolu_1", name: "Write", input: .object(["file_path": .string("/r/README.md"), "content": .string("# R\n")])),
        .toolResult(toolUseID: "toolu_1", text: "File created", isError: false),
        .toolUse(id: "toolu_2", name: "Bash", input: .object(["command": .string("rm -rf build")])),
        .toolResult(toolUseID: "toolu_2", text: "denied", isError: true),
        .user(uuid: "u3", text: "try again", imageCount: 1),
    ])
}

@Test func garbageAndUnknownLinesAreSkipped() {
    #expect(TranscriptParser.parse(line: "not json").isEmpty)
    #expect(TranscriptParser.parse(line: "{\"type\":\"brand-new-type\",\"x\":1}").isEmpty)
    #expect(TranscriptParser.parse(line: "{\"type\":\"assistant\"}").isEmpty)
    #expect(TranscriptParser.parse(line: "").isEmpty)
}

@Test func compactSummaryIsItsOwnRecord() {
    let line = #"{"type":"user","uuid":"c1","isCompactSummary":true,"message":{"content":"Summary text"}}"#
    #expect(TranscriptParser.parse(line: line) == [.compactSummary(uuid: "c1", text: "Summary text")])
}

@Test func unwrapsHcSendEnvelope() {
    let a = #"{"type":"user","uuid":"u9","message":{"content":"<hc from=\"t12\">ship it</hc>"}}"#
    let b = #"{"type":"user","uuid":"u9","message":{"content":"<hc>ship it</hc>"}}"#
    let expected: [TranscriptRecord] = [.user(uuid: "u9", text: "ship it", imageCount: 0)]
    #expect(TranscriptParser.parse(line: a) == expected)
    #expect(TranscriptParser.parse(line: b) == expected)
    let mid = #"{"type":"user","uuid":"u8","message":{"content":"see <hc>x</hc> here"}}"#
    #expect(TranscriptParser.parse(line: mid) == [.user(uuid: "u8", text: "see x here", imageCount: 0)])
}

@Test func hugeToolResultIsTruncated() {
    let big = String(repeating: "x", count: 3_000_000)
    let line = #"{"type":"user","uuid":"u","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":""# + big + #""}]}}"#
    let clock = ContinuousClock()
    var parsed: [TranscriptRecord] = []
    let elapsed = clock.measure { parsed = TranscriptParser.parse(line: line) }
    #expect(elapsed < .seconds(2))
    guard case .toolResult(_, let text, _) = parsed.first else { Issue.record("no result"); return }
    #expect(text.count < 4_100)
    #expect(text.hasSuffix("… 2996000 more characters"))
}

@Test func previewKeepsMultibyteTextUnderTheCharacterLimit() {
    let text = String(repeating: "é", count: 3_000)   // 6000 UTF-8 bytes, 3000 characters
    #expect(TranscriptParser.preview(text) == text)
    let over = String(repeating: "é", count: 4_005)
    let cut = TranscriptParser.preview(over)
    #expect(cut.hasPrefix(String(repeating: "é", count: 4_000) + "\n"))
    #expect(cut.hasSuffix("… 5 more characters"))
}

@Test func compactSummaryStringContentIsTruncated() {
    let big = String(repeating: "x", count: 10_000)
    let line = #"{"type":"user","uuid":"c","isCompactSummary":true,"message":{"content":""# + big + #""}}"#
    guard case .compactSummary(_, let text) = TranscriptParser.parse(line: line).first else { Issue.record("no summary"); return }
    #expect(text.count < 4_100)
}

@Test func recordsWithoutUUIDGetStableDistinctIDs() {
    let a = #"{"type":"user","message":{"content":"first"}}"#
    let b = #"{"type":"user","message":{"content":"second"}}"#
    #expect(TranscriptParser.parse(line: a) == TranscriptParser.parse(line: a))
    var t = Transcript()
    t.append(TranscriptParser.parse(line: a) + TranscriptParser.parse(line: b))
    #expect(t.items.count == 2)
    let x = #"{"type":"assistant","message":{"content":[{"type":"text","text":"one"}]}}"#
    let y = #"{"type":"assistant","message":{"content":[{"type":"text","text":"two"}]}}"#
    var t2 = Transcript()
    t2.append(TranscriptParser.parse(line: x) + TranscriptParser.parse(line: y))
    #expect(t2.items.count == 2)
}

@Test func emptyThinkingIsDropped() {
    let line = #"{"type":"assistant","uuid":"a9","message":{"content":[{"type":"thinking","thinking":"","signature":"sig"},{"type":"thinking","thinking":"  \n "},{"type":"text","text":"Hi"}]}}"#
    #expect(TranscriptParser.parse(line: line) == [.assistantText(uuid: "a9#2", text: "Hi")])
}

@Test func queuedCommandAttachmentIsAUserMessage() {
    let line = #"{"type":"attachment","uuid":"a1","attachment":{"type":"queued_command","prompt":"<hc from=\"t4r\">queued two</hc>","commandMode":"prompt"}}"#
    #expect(TranscriptParser.parse(line: line) == [.user(uuid: "a1", text: "queued two", imageCount: 0)])
    #expect(TranscriptParser.parse(line: #"{"type":"queue-operation","operation":"enqueue","content":"x"}"#).isEmpty)
    #expect(TranscriptParser.parse(line: #"{"type":"attachment","uuid":"a2","attachment":{"type":"todo"}}"#).isEmpty)
}

/// Other modes carry task and teammate notifications, already shown from their own records.
@Test func queuedCommandOfAnotherModeIsSkipped() {
    let line = #"{"type":"attachment","uuid":"a3","attachment":{"type":"queued_command","prompt":"<task-notification><status>completed</status></task-notification>","commandMode":"task-notification"}}"#
    #expect(TranscriptParser.parse(line: line).isEmpty)
    #expect(TranscriptParser.parse(line: #"{"type":"attachment","uuid":"a4","attachment":{"type":"queued_command","prompt":"x"}}"#).isEmpty)
}

@Test func recordedQueueLinesGiveOneUserMessage() throws {
    let records = try Fixture.text("transcript-queued.jsonl").split(separator: "\n").flatMap { TranscriptParser.parse(line: String($0)) }
    #expect(records.count == 1)
    if case .user(_, let text, _) = records.first { #expect(text == "after that, say bye") } else { Issue.record("not a user record") }
}
