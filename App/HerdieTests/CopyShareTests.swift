import Testing
import UIKit
@testable import Herdie
@testable import HerdieCore

@Test func copyTextForEachRow() {
    #expect(MessageCopy.text(for: .user(id: "u", text: "fix it", imageCount: 1)) == "fix it")
    #expect(MessageCopy.text(for: .assistant(id: "a", text: "**Done**")) == "**Done**")
    #expect(MessageCopy.text(for: .thinking(id: "t", text: "hmm")) == "hmm")
    #expect(MessageCopy.text(for: .command(id: "c", text: "/cost")) == "/cost")
    #expect(MessageCopy.text(for: .compactSummary(id: "s", text: "summary")) == "summary")
    #expect(MessageCopy.text(for: .notice(id: "n", title: "Task done", detail: "exit 0")) == "Task done\nexit 0")
    #expect(MessageCopy.text(for: .notice(id: "n", title: "Task done", detail: nil)) == "Task done")
    #expect(MessageCopy.text(for: .newSession(id: "x")) == nil)
    let call = ToolCall(id: "b", name: "Bash", input: .object(["command": .string("ls")]), result: ToolResult(text: "a.txt", isError: false))
    #expect(MessageCopy.text(for: .tool(call)) == "ls\n\na.txt")
    let open = ToolCall(id: "b2", name: "Bash", input: .object(["command": .string("ls")]), result: nil)
    #expect(MessageCopy.text(for: .tool(open)) == "ls")
}

@Test func fileShareSharesWholeTextOnly() {
    let whole = TextWindow(firstLine: 1, lines: ["a", "b"], totalLines: 2)
    #expect(FileShare.make(content: .lines(whole), path: "/r/a.txt") == .text("a\nb"))
    let part = TextWindow(firstLine: 1, lines: ["a"], totalLines: 900)
    #expect(FileShare.make(content: .lines(part), path: "/r/a.txt") == .path("/r/a.txt"))
    #expect(FileShare.make(content: .loading, path: "/r/a.txt") == nil)
    #expect(FileShare.make(content: .failed("gone"), path: "/r/a.txt") == nil)
    #expect(FileShare.make(content: .unsupported(size: 3), path: "/r/a.bin") == .path("/r/a.bin"))
    #expect(FileShare.make(content: .image(UIImage()), path: "/r/a.png") == .image)
}
