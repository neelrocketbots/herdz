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

/// Pinned keys (a chat on screen, or one holding a draft) are never pushed out; the rest go as usual.
@Test func recentKeysNeverEvictPinnedKeys() {
    var r = RecentKeys<String>(capacity: 2)
    r.touch("a"); r.touch("b")
    #expect(r.touch("c", pinned: { $0 == "a" }) == ["b"])  // a is older but pinned: b goes
    #expect(r.keys == ["c", "a"])
    #expect(r.touch("d", pinned: { _ in true }).isEmpty)    // all pinned: over capacity rather than lose one
    #expect(r.keys == ["d", "c", "a"])
    #expect(r.keep(1, pinned: { $0 == "a" }) == ["d", "c"]) // oldest unpinned first, until one is left
    #expect(r.keys == ["a"])
    r.touch("e"); r.touch("f", pinned: { $0 == "a" })
    #expect(r.keys == ["f", "a"])
    #expect(r.touch("g") == ["a"])                          // unpinned: the oldest goes again
    #expect(r.keys == ["g", "f"])
    #expect(r.touch("h", pinned: { $0 != "h" }).isEmpty)   // the key just used is never the one pushed out
    #expect(r.keys == ["h", "g", "f"])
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

@Test func trimSkipsWhenNoLongerAllowed() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...50).map(assistant).joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil))
    while await reader.needsBackfill { _ = try await reader.loadEarlier() }
    await reader.trim(toItems: 10, if: { false })
    #expect(await reader.transcript.items.count == 50)
    #expect(await !reader.hasEarlier)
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

/// After `/clear`: the new session is short, so no line cut, but the old session's items still go.
@Test func trimDropsEarlierSessions() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...50).map(assistant).joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", (101...105).map(assistant).joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    func ref(_ id: String) -> SessionRef {
        SessionRef(configDir: "/c", sessionID: id, cwd: "/r", transcriptPath: "/c/projects/-r/\(id).jsonl", updatedAt: nil)
    }
    _ = try await reader.refresh(session: ref("s1"))
    while await reader.needsBackfill { _ = try await reader.loadEarlier() }
    _ = try await reader.refresh(session: ref("s2"))
    #expect(await reader.transcript.items.count == 50 + 1 + 5)
    await reader.trim(toItems: 10)
    #expect(await reader.transcript.items.map(\.id) == (101...105).map { "a\($0)#0" })
    #expect(await !reader.hasEarlier)
}

/// The cut falls inside a line with several items: the whole line is kept, and paging reads back the rest.
@Test func trimKeepsAWholeLine() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let lines = (1...20).map { n in
        #"{"type":"assistant","uuid":"a\#(n)","message":{"content":[{"type":"text","text":"x"},{"type":"text","text":"y"},{"type":"text","text":"z"}]}}"#
    }
    src.set(path, lines.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil))
    while await reader.needsBackfill { _ = try await reader.loadEarlier() }
    let all = await reader.transcript.items.map(\.id)
    #expect(all.count == 60)
    await reader.trim(toItems: 10)               // item 50 is line 17's third: all of line 17 stays
    #expect(await reader.transcript.items.map(\.id) == Array(all[48...]))
    var t = await reader.transcript
    while await reader.hasEarlier { t = try await reader.loadEarlier() }
    #expect(t.items.map(\.id) == all)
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

@Test func cutRequestCountsArePartial() {
    let edit: [String: JSONValue] = ["file_path": .string("/r/a"), "old_string": .string("a"), "new_string": .string("b")]
    let whole = ApprovalPrompt(pending: ToolCall(id: "t", name: "Edit", input: .object(edit), result: nil))
    #expect(whole.diffStats == "+1 −1")
    var cut = edit; cut[TranscriptParser.truncatedKey] = .bool(true)
    let partial = ApprovalPrompt(pending: ToolCall(id: "t", name: "Edit", input: .object(cut), result: nil))
    #expect(partial.diffStats == "+1 −1+")
    #expect(partial.spokenDiffStats == "At least 1 line added, 1 removed")
}
