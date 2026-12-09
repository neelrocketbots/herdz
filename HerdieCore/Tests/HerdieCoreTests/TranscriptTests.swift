import Testing
@testable import HerdieCore

@Test func pairsToolUseWithResult() {
    var t = Transcript()
    t.append([.toolUse(id: "a", name: "Bash", input: .object(["command": .string("ls")]))])
    #expect(t.pendingToolUse?.id == "a")
    t.append([.toolResult(toolUseID: "a", text: "ok", isError: false)])
    #expect(t.pendingToolUse == nil)
    guard case .tool(let call) = t.items.last else { Issue.record("not a tool"); return }
    #expect(call.result == ToolResult(text: "ok", isError: false))
    #expect(t.items.count == 1)
}

@Test func pendingIsTheLastUnmatchedToolUse() {
    var t = Transcript()
    t.append([.toolUse(id: "a", name: "Read", input: .object([:])),
              .toolUse(id: "b", name: "Write", input: .object([:])),
              .toolResult(toolUseID: "a", text: "", isError: false)])
    #expect(t.pendingToolUse?.id == "b")
}

@Test func resultForUnknownToolIsIgnored() {
    var t = Transcript()
    t.append([.toolResult(toolUseID: "zzz", text: "x", isError: false)])
    #expect(t.items.isEmpty)
}

@Test func prependKeepsOrderAndPairsAcrossPages() {
    var t = Transcript()
    t.append([.toolResult(toolUseID: "a", text: "done", isError: false), .assistantText(uuid: "z", text: "after")])
    t.prepend([.user(uuid: "u", text: "hi", imageCount: 0), .toolUse(id: "a", name: "Bash", input: .object([:]))])
    #expect(t.items.map(\.id) == ["u", "a", "z"])
    guard case .tool(let call) = t.items[1] else { Issue.record("not a tool"); return }
    #expect(call.result?.text == "done")
    #expect(t.pendingToolUse == nil)
}

@Test func newSessionDividerAndDuplicateRecordsIgnored() {
    var t = Transcript()
    t.append([.assistantText(uuid: "x#0", text: "one")])
    t.append([.assistantText(uuid: "x#0", text: "one")])
    t.startNewSession(id: "s2")
    #expect(t.items.map(\.id) == ["x#0", "session:s2"])
    #expect(t.lastAssistantText == "one")
}

@Test func containsUserText() {
    var t = Transcript()
    t.append([.user(uuid: "u", text: "ship it", imageCount: 0)])
    #expect(t.contains(userText: "ship it"))
    #expect(!t.contains(userText: "nope"))
}

@Test func editSummaryHasDiff() {
    let call = ToolCall(id: "e", name: "Edit", input: .object([
        "file_path": .string("/r/App.swift"), "old_string": .string("let a = 1\nlet b = 2"), "new_string": .string("let a = 1\nlet b = 3"),
    ]), result: nil)
    let s = ToolSummary(call)
    #expect(s.title == "Edit App.swift")
    #expect(s.target == "/r/App.swift")
    #expect(s.diff == [
        DiffLine(kind: .context, text: "let a = 1"),
        DiffLine(kind: .removed, text: "let b = 2"),
        DiffLine(kind: .added, text: "let b = 3"),
    ])
}

@Test func bashAndWriteSummaries() {
    #expect(ToolSummary(ToolCall(id: "b", name: "Bash", input: .object(["command": .string("npm test")]), result: nil)).target == "npm test")
    let w = ToolSummary(ToolCall(id: "w", name: "Write", input: .object(["file_path": .string("/r/a.txt"), "content": .string("x\ny")]), result: nil))
    #expect(w.title == "Write a.txt")
    #expect(w.diff == [DiffLine(kind: .added, text: "x"), DiffLine(kind: .added, text: "y")])
    // A trailing newline ends the last line: no extra empty "+" row, and the count matches the Mac's.
    let nl = ToolSummary(ToolCall(id: "w", name: "Write", input: .object(["file_path": .string("/r/a.txt"), "content": .string("x\ny\n")]), result: nil))
    #expect(nl.diff == [DiffLine(kind: .added, text: "x"), DiffLine(kind: .added, text: "y")])
    let blank = ToolSummary(ToolCall(id: "w", name: "Write", input: .object(["file_path": .string("/r/a.txt"), "content": .string("x\n\n")]), result: nil))
    #expect(blank.diff == [DiffLine(kind: .added, text: "x"), DiffLine(kind: .added, text: "")])
    let edit = ToolSummary(ToolCall(id: "e", name: "Edit", input: .object(["file_path": .string("/r/a.txt"), "old_string": .string("a\n"), "new_string": .string("b\n")]), result: nil))
    #expect(edit.diff == [DiffLine(kind: .removed, text: "a"), DiffLine(kind: .added, text: "b")])
    let unknown = ToolSummary(ToolCall(id: "u", name: "mcp__thing__do", input: .object([:]), result: nil))
    #expect(unknown.title == "mcp__thing__do")
    #expect(unknown.target == nil)
}

@Test func twoOpenCallsAreUnmatched() {
    var t = Transcript()
    t.append([.toolUse(id: "a", name: "Bash", input: .object([:])),
              .toolUse(id: "b", name: "Write", input: .object([:]))])
    #expect(t.pendingToolUse == nil)
}

@Test func openSubagentCallIsUnmatched() {
    for name in ["Task", "Agent"] {
        var t = Transcript()
        t.append([.toolUse(id: "a", name: name, input: .object([:]))])
        #expect(t.pendingToolUse == nil)
    }
}

@Test func singleOpenBashCallIsMatched() {
    var t = Transcript()
    t.append([.toolUse(id: "a", name: "Read", input: .object([:])),
              .toolResult(toolUseID: "a", text: "", isError: false),
              .toolUse(id: "b", name: "Bash", input: .object(["command": .string("ls")]))])
    #expect(t.pendingToolUse?.id == "b")
}

@Test func openCallsBeforeTheLatestDividerDoNotCount() {
    var t = Transcript()
    t.append([.toolUse(id: "a", name: "Bash", input: .object([:]))])
    t.startNewSession(id: "s2")
    t.append([.toolUse(id: "b", name: "Bash", input: .object([:]))])
    #expect(t.pendingToolUse?.id == "b")
}

@Test func prependGoesAfterTheLatestDivider() {
    var t = Transcript()
    t.append([.assistantText(uuid: "a1", text: "old")])
    t.startNewSession(id: "s2")
    t.append([.assistantText(uuid: "b2", text: "tail")])
    t.prepend([.assistantText(uuid: "b1", text: "earlier")])
    #expect(t.items.map(\.id) == ["a1", "session:s2", "b1", "b2"])
}

@Test func containsUserTextMatchesCommands() {
    var t = Transcript()
    t.append([.command(uuid: "c#h0", text: "/review PR 1")])
    #expect(t.contains(userText: "/review PR 1"))
}

@Test func fileToolsGiveAFileRef() {
    let read = ToolCall(id: "1", name: "Read", input: .object(["file_path": .string("/r/a.swift"), "offset": .int(120), "limit": .int(40)]), result: nil)
    #expect(ToolSummary.fileRef(read) == FileRef(path: "/r/a.swift", line: 120))
    let readTop = ToolCall(id: "2", name: "Read", input: .object(["file_path": .string("/r/a.swift")]), result: nil)
    #expect(ToolSummary.fileRef(readTop) == FileRef(path: "/r/a.swift"))
    let edit = ToolCall(id: "3", name: "Edit", input: .object(["file_path": .string("/r/b.ts"), "old_string": .string("a"), "new_string": .string("b")]), result: nil)
    #expect(ToolSummary.fileRef(edit) == FileRef(path: "/r/b.ts"))
    let nb = ToolCall(id: "4", name: "NotebookEdit", input: .object(["notebook_path": .string("/r/n.ipynb")]), result: nil)
    #expect(ToolSummary.fileRef(nb) == FileRef(path: "/r/n.ipynb"))
    let bash = ToolCall(id: "5", name: "Bash", input: .object(["command": .string("cat a.swift")]), result: nil)
    #expect(ToolSummary.fileRef(bash) == nil)
    let grep = ToolCall(id: "6", name: "Grep", input: .object(["pattern": .string("x"), "path": .string("/r")]), result: nil)
    #expect(ToolSummary.fileRef(grep) == nil)
}
