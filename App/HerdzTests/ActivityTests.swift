import Foundation
import Synchronization
import Testing
@testable import Herdz
@testable import HerdzCore

@Test func runningLineCountsSubagentsAndCommands() {
    #expect(ActivityLabels.runningLine(subagents: 2, commands: 1) == "2 subagents · 1 command running")
    #expect(ActivityLabels.runningLine(subagents: 1, commands: 0) == "1 subagent running")
    #expect(ActivityLabels.runningLine(subagents: 0, commands: 3) == "3 commands running")
    #expect(ActivityLabels.runningLine(subagents: 0, commands: 0) == "")
}

@Test func outcomesShowTheExitCode() {
    #expect(ActivityLabels.outcome(.done) == "exit 0")
    #expect(ActivityLabels.outcome(.failed(exitCode: 2)) == "exit 2")
    #expect(ActivityLabels.outcome(.failed(exitCode: nil)) == "Failed")
    #expect(ActivityLabels.outcome(.stopped) == "Stopped")
    #expect(ActivityLabels.outcome(.running) == nil)
}

@Test func theReportCardReplacesTheSameClosingReply() {
    let items: [ChatItem] = [.user(id: "u", text: "Go", imageCount: 0), .assistant(id: "a", text: "All pass.\n")]
    #expect(SubagentChatView.rows(items, report: "All pass.").map(\.id) == ["u"])
    #expect(SubagentChatView.rows(items, report: "Something else").map(\.id) == ["u", "a"])
    #expect(SubagentChatView.rows(items, report: nil).map(\.id) == ["u", "a"])
}

/// The sent texts, shared with the fake send (a Mutex can't be passed by value).
private final class SentBox: Sendable { let lock = Mutex<[String]>([]) }

@MainActor private func relayModel(state: String, sent: SentBox) throws -> ChatModel {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"\#(state)","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, text in sent.lock.withLock { $0.append(text) }; return true }, stop: { _ in "" }, approve: { _, _, _, _ in })
    return ChatModel(terminalID: "t1", store: store, deps: deps)
}

@MainActor @Test func relaySendsTheWrappedMessageToTheMainAgent() async throws {
    let sent = SentBox()
    let model = try relayModel(state: "idle", sent: sent)
    model.draft = "my own draft"
    #expect(await model.relay(to: "a1b2", text: "  also clean dist  "))
    let message = try #require(sent.lock.withLock { $0 }.first)
    #expect(message == #"Use SendMessage to tell your subagent "Subagent" (agent id a1b2): also clean dist"#)
    #expect(SubagentRelay.parse(message)?.text == "also clean dist")
    // The main composer's draft is untouched.
    #expect(model.draft == "my own draft")
    #expect(model.pendingItems.map(\.text) == [message])
}

@MainActor @Test func relayQueuesWhileTheMainAgentWorks() async throws {
    let sent = SentBox()
    let model = try relayModel(state: "working", sent: sent)
    #expect(await model.relay(to: "a1", text: "hi"))
    #expect(model.pendingItems.first?.queued == true)
}

@MainActor @Test func relayWaitsWhileBlockedAndIgnoresEmptyText() async throws {
    let sent = SentBox()
    let blocked = try relayModel(state: "blocked", sent: sent)
    #expect(await blocked.relay(to: "a1", text: "hi") == false)
    let idle = try relayModel(state: "idle", sent: sent)
    #expect(await idle.relay(to: "a1", text: "   ") == false)
    #expect(sent.lock.withLock { $0 }.isEmpty)
}
