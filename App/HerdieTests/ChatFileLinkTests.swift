import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func chatPreviewNeedsASession() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/Users/me/.claude", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in },
        files: FilePreviewDeps(source: src, runner: FakeRunner())
    )
    let chat = ChatModel(terminalID: "t1", store: store, deps: deps)
    #expect(chat.previewModel(for: FileRef(path: "a.swift")) == nil)
    await chat.refresh()
    #expect(chat.previewModel(for: FileRef(path: "a.swift"))?.path == "/r/a.swift")
    #expect(chat.previewModel(for: FileRef(path: "~/x.md"))?.path == "/Users/me/x.md")
}
