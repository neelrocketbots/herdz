import Testing
@testable import HerdieCore

@Test func hugeToolInputStringsAreCutAndFlagged() throws {
    let big = String(repeating: "x", count: 50_000)
    let line = #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/r/a.txt","content":""# + big + #""}}]}}"#
    guard case .toolUse(_, _, let input) = try #require(TranscriptParser.parse(line: line).first) else { Issue.record("no tool use"); return }
    #expect(input["content"]?.stringValue?.count == TranscriptParser.inputLimit)
    #expect(input["file_path"]?.stringValue == "/r/a.txt")
    #expect(input[TranscriptParser.truncatedKey] == .bool(true))
}

@Test func smallToolInputIsUntouched() {
    let input: JSONValue = .object(["command": .string("ls"), "edits": .array([.object(["old_string": .string("a")])])])
    #expect(TranscriptParser.cappedInput(input) == input)
}

@Test func multiEditStringsAreCutToo() {
    let big = String(repeating: "y", count: 20_000)
    let capped = TranscriptParser.cappedInput(.object(["edits": .array([.object(["new_string": .string(big)])])]))
    #expect(capped["edits"]?.arrayValue?.first?["new_string"]?.stringValue?.count == TranscriptParser.inputLimit)
    #expect(capped[TranscriptParser.truncatedKey] == .bool(true))
}

@Test func recentKeysEvictsTheLeastRecentlyUsed() {
    var r = RecentKeys<String>(capacity: 3)
    #expect(r.touch("a").isEmpty)
    r.touch("b"); r.touch("c")
    r.touch("a")                               // a is the most recent again
    #expect(r.touch("d") == ["b"])
    #expect(r.keys == ["d", "a", "c"])
    #expect(r.keep(1) == ["a", "c"])
    #expect(r.keys == ["d"])
}

private func assistant(_ n: Int) -> String {
    #"{"type":"assistant","uuid":"a\#(n)","message":{"content":[{"type":"text","text":"m\#(n)"}]}}"#
}

@Test func trimKeepsNewestItemsAndPagesTheRestBackIn() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...50).map(assistant).joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    let ref = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    _ = try await reader.refresh(session: ref)
    while await reader.needsBackfill { _ = try await reader.loadEarlier() }
    #expect(await reader.transcript.items.count == 50)
    await reader.trim(toItems: 10)
    #expect(await reader.transcript.items.map(\.id) == (41...50).map { "a\($0)#0" })
    #expect(await reader.hasEarlier)
    var t = await reader.transcript
    while await reader.hasEarlier { t = try await reader.loadEarlier() }
    #expect(t.items.map(\.id) == (1...50).map { "a\($0)#0" })
}

@Test func trimIsANoOpUnderTheLimit() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...5).map(assistant).joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil))
    await reader.trim(toItems: 10)
    #expect(await reader.transcript.items.count == 5)
    #expect(await !reader.hasEarlier)
}

/// Orphan results are bounded like snapshots: only calls just before the cut keep theirs.
@Test func trimKeepsOnlyResultsNearTheCut() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    var lines: [String] = []
    for n in 1...20 {
        lines.append(#"{"type":"assistant","uuid":"c\#(n)","message":{"content":[{"type":"tool_use","id":"t\#(n)","name":"Bash","input":{"command":"ls"}}]}}"#)
        lines.append(#"{"type":"user","uuid":"r\#(n)","message":{"content":[{"type":"tool_result","tool_use_id":"t\#(n)","content":"out\#(n)"}]}}"#)
    }
    src.set(path, lines.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil))
    while await reader.needsBackfill { _ = try await reader.loadEarlier() }
    let full = await reader.transcript
    #expect(full.items.count == 20)
    await reader.trim(toItems: 5)
    let t = await reader.transcript
    #expect(t.items.count == 5)
    let keptAll = full.suffix(from: 15, keepingResults: true).orphanBytes   // all 15 dropped results
    #expect(t.orphanBytes * 5 < keptAll)                                    // at most the one by the cut
}

@Test func approvePromptSaysWhenTheRequestWasCut() {
    let capped = TranscriptParser.cappedInput(.object(["file_path": .string("/r/a"), "content": .string(String(repeating: "z", count: 20_000))]))
    #expect(ApprovalPrompt(pending: ToolCall(id: "t", name: "Write", input: capped, result: nil)).isTruncated)
    #expect(!ApprovalPrompt(pending: ToolCall(id: "t", name: "Bash", input: .object(["command": .string("ls")]), result: nil)).isTruncated)
}
