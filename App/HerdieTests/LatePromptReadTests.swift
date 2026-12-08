import Foundation
import Synchronization
import Testing
@testable import Herdie
@testable import HerdieCore

// A prompt whose call can only be named after the 10 s "reading" window: the first subagent listing after the
// block failed or predates it (Task 10 item 8c). The card must still turn from the fallback into the real one.

private let path = "/c/projects/-r/s1.jsonl"
private let colourInput = #"{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red"},{"label":"Green"}]}]}"#
private let questionMsg = "answer: Which colour? (Red · Green)"
private let bashMsg = "approve Bash: python3 -c 1"

private func blockedJSON(kind: String, msg: String, statusMs: Int = 2_000_000) -> String {
    #"{"address":"t1","state":"live","turn":1,"status_ms":\#(statusMs),"status":{"state":"blocked","app":"claude-code","kind":"\#(kind)","msg":"\#(msg)"},"foreground":{"pid":42,"argv":["claude"]}}"#
}

private let workingJSON =
    #"{"address":"t1","state":"live","turn":1,"status_ms":1000000,"status":{"state":"working","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#

private func toolLine(_ id: String, _ name: String, _ input: String) -> String {
    #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":""# + id + #"","name":""# + name + #"","input":"# + input + "}]}}\n"
}

@MainActor private func makeModel(_ json: String, line: String, runner: StatusRunner,
                                  src: MemorySource = MemorySource()) throws -> (ChatModel, HerdrStore) {
    src.set(path, line)
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: json)])
    var d = ChatDeps(locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
                     source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in })
    d.runner = runner
    return (ChatModel(terminalID: "t1", store: store, deps: d), store)
}

@MainActor private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
}

private extension StatusRunner {
    var listings: Int { lines.withLock { $0.filter { !$0.hasPrefix("git -C") }.count } }
}

/// The reading window gave up long ago (`blockedSince` 11 s back) and the forced listing on open failed: the
/// question is named once a later listing lands, and the card turns from the fallback into the question.
@MainActor @Test(.timeLimit(.minutes(1))) func aQuestionResolvesAfterTheReadingWindow() async throws {
    let runner = StatusRunner()
    runner.failListing.withLock { $0 = true }
    runner.listing.withLock { $0 = "2001\n" }
    let (m, _) = try makeModel(blockedJSON(kind: "question", msg: questionMsg),
                               line: toolLine("toolu_q", "AskUserQuestion", colourInput), runner: runner)
    m.updatePromptRead(now: .now - PromptRead.giveUpAfter - .seconds(1))
    let run = Task { await m.run() }
    defer { run.cancel() }
    try await waitUntil { runner.listings >= 1 }
    #expect(m.pendingApproval == nil)
    #expect(!m.isReadingPrompt)
    guard case .fallback = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    runner.failListing.withLock { $0 = false }                 // the link is back
    try await waitUntil { m.pendingApproval != nil }
    #expect(m.pendingApproval?.call.id == "toolu_q")
    guard case .question = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

/// The same for a permission prompt, with the first listings from before the block began (Mac clock 1999 s).
@MainActor @Test(.timeLimit(.minutes(1))) func aPermissionResolvesAfterTheReadingWindow() async throws {
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "1999\n" }
    let (m, _) = try makeModel(blockedJSON(kind: "permission", msg: bashMsg),
                               line: toolLine("toolu_b", "Bash", #"{"command":"python3 -c 1"}"#), runner: runner)
    m.updatePromptRead(now: .now - PromptRead.giveUpAfter - .seconds(1))
    let run = Task { await m.run() }
    defer { run.cancel() }
    try await waitUntil { runner.listings >= 1 }
    #expect(m.pendingApproval == nil)
    runner.listing.withLock { $0 = "2001\n" }
    try await waitUntil { m.pendingApproval != nil }
    #expect(m.pendingApproval?.call.id == "toolu_b")
    guard case .permission(let prompt, _) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(prompt.decisions == [.yes, .no])
}

/// Once named, the listing goes back to its usual pace: no listing every second while the prompt waits.
@MainActor @Test(.timeLimit(.minutes(1))) func aNamedPromptStopsTheFastListing() async throws {
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "1999\n" }
    let (m, _) = try makeModel(blockedJSON(kind: "question", msg: questionMsg),
                               line: toolLine("toolu_q", "AskUserQuestion", colourInput), runner: runner)
    m.updatePromptRead(now: .now - PromptRead.giveUpAfter - .seconds(1))
    let run = Task { await m.run() }
    defer { run.cancel() }
    try await waitUntil { runner.listings >= 1 }
    runner.listing.withLock { $0 = "2001\n" }
    try await waitUntil { m.pendingApproval != nil }
    #expect(m.pendingApproval != nil)
    let after = runner.listings
    try await Task.sleep(for: .seconds(3))
    #expect(runner.listings == after)
}

/// A chat that was off screen when the block began, and whose `blockedSince` was kept from an earlier block:
/// reopened, it names the call once a listing from after the block lands, even if the one on open failed.
@MainActor @Test(.timeLimit(.minutes(1))) func aReopenedChatResolvesAPromptThatBeganAway() async throws {
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "901\n" }                  // the Mac's clock during the earlier prompt
    let (m, store) = try makeModel(blockedJSON(kind: "question", msg: questionMsg, statusMs: 900_000),
                                   line: toolLine("toolu_q", "AskUserQuestion", colourInput), runner: runner)
    // On screen during an earlier prompt, long enough for the window to give up; then the chat closed.
    m.updatePromptRead(now: .now - PromptRead.giveUpAfter - .seconds(1))
    let first = Task { await m.run() }
    try await waitUntil { runner.listings >= 1 }
    first.cancel()
    await first.value
    // Away: the earlier prompt was answered on the Mac, and a new one began.
    store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: workingJSON)])
    store.applySnapshot(seq: 3, terminals: [try JSONValue(parsing: blockedJSON(kind: "question", msg: questionMsg))])
    // Reopened (`AppModel.chatModel(for:)` syncs the agent); the listing on open fails.
    runner.failListing.withLock { $0 = true }
    m.syncAgent()
    let again = Task { await m.run() }
    defer { again.cancel() }
    let before = runner.listings
    try await Task.sleep(for: .milliseconds(2500))             // every listing in this while fails
    #expect(runner.listings > before)
    #expect(m.pendingApproval == nil)
    runner.listing.withLock { $0 = "2001\n" }
    runner.failListing.withLock { $0 = false }
    try await waitUntil { m.pendingApproval != nil }
    #expect(m.pendingApproval?.call.id == "toolu_q")
    guard case .question = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

/// After the window, the transcript is re-read at the same pace as the listing: a call that lands late in the
/// transcript (and a listing from after the block) still name it.
@MainActor @Test(.timeLimit(.minutes(1))) func aCallWrittenAfterTheWindowIsStillRead() async throws {
    let runner = StatusRunner()
    runner.listing.withLock { $0 = "1999\n" }
    let src = MemorySource()
    let user = #"{"type":"user","uuid":"u1","message":{"role":"user","content":"Ask me"}}"# + "\n"
    let (m, _) = try makeModel(blockedJSON(kind: "question", msg: questionMsg), line: user, runner: runner, src: src)
    m.updatePromptRead(now: .now - PromptRead.giveUpAfter - .seconds(1))
    let run = Task { await m.run() }
    defer { run.cancel() }
    try await waitUntil { runner.listings >= 1 }
    try await Task.sleep(for: .milliseconds(1500))
    #expect(m.pendingApproval == nil)
    src.set(path, user + toolLine("toolu_q", "AskUserQuestion", colourInput))
    runner.listing.withLock { $0 = "2001\n" }
    try await waitUntil { m.pendingApproval != nil }
    #expect(m.pendingApproval?.call.id == "toolu_q")
    guard case .question = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}
