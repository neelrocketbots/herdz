import Foundation
import Testing
@testable import Herdz
@testable import HerdzCore

private final class Reads: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var failing = false
    func add(_ s: String) { lock.withLock { log.append(s) } }
    var all: [String] { lock.withLock { log } }
    var shouldFail: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }
}

@MainActor @Test func previewKeepsTheLastEightLines() async {
    let text = (1...12).map { "line \($0)" }.joined(separator: "\n\n")
    let m = PanePreviewModel(terminalID: "t2") { _, _ in text }
    await m.refresh()
    #expect(m.lines == (5...12).map { "line \($0)" })
}

@MainActor @Test func previewReadsTheScreenOnly() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { t, history in reads.add("\(t):\(history)"); return "" }
    await m.refresh()
    #expect(reads.all == ["t2:0"])
}

@MainActor @Test func failedReadKeepsTheLastPreview() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in
        if reads.shouldFail { throw ActionError.unavailable }
        return "ready"
    }
    await m.refresh()
    reads.shouldFail = true
    await m.refresh()
    #expect(m.lines == ["ready"])
}

/// Polls `condition` until it holds or `timeout` passes.
@MainActor private func until(timeout: Duration = .seconds(10), _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor @Test func previewPollsWhileRunning() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in reads.add("r"); return "" }
    let task = Task { await m.run(every: .milliseconds(20)) }
    await until { reads.all.count >= 3 }
    task.cancel()
    await task.value
    #expect(reads.all.count >= 3)
}

@MainActor @Test func pollingStopsAfterCancel() async throws {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in reads.add("r"); return "" }
    let task = Task { await m.run(every: .milliseconds(10)) }
    await until { reads.all.count >= 2 }
    task.cancel()
    await task.value
    let after = reads.all.count
    try await Task.sleep(for: .milliseconds(100))   // long enough for ten more reads, were it still polling
    #expect(reads.all.count == after)
}

@MainActor @Test func failedReadIsFollowedByAnotherRead() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in
        reads.add("r")
        if reads.all.count == 1 { throw ActionError.unavailable }
        return "back"
    }
    let task = Task { await m.run(every: .milliseconds(5)) }
    await until { m.lines == ["back"] }
    task.cancel()
    await task.value
    #expect(m.lines == ["back"])
    #expect(reads.all.count >= 2)
}

@Test func backoffDoublesThenCaps() {
    let d = { (f: Int) in PanePreviewModel.delay(base: .seconds(2), failures: f) }
    #expect(d(0) == .seconds(2))
    #expect(d(1) == .seconds(4))
    #expect(d(2) == .seconds(8))
    #expect(d(3) == .seconds(10))
    #expect(d(9) == .seconds(10))
}

@MainActor @Test func anAgentCardDropsClaudesInputBoxAndFooter() async {
    let screen = "⏺ Done\n" + String(repeating: "─", count: 30) + "\n❯ \n" + String(repeating: "─", count: 30) + "\n  Opus 5.5 · medium\n"
    let m = PanePreviewModel(terminalID: "t1") { _, _ in screen }
    m.isAgent = true
    await m.refresh()
    #expect(m.lines == ["⏺ Done"])
    m.isAgent = false
    await m.refresh()
    #expect(m.lines.last == "  Opus 5.5 · medium")
}

// MARK: PaneConfirm

@MainActor private func pane(_ address: String, title: String = "Fix tests", cwd: String = "/Users/me/Dev/acme-web") throws -> Terminal {
    let store = HerdrStore()
    let json: [String: JSONValue] = [
        "address": .string(address), "state": .string("live"), "turn": .int(0), "title": .string(title),
        "argv": .array([.string("/bin/zsh")]), "cwd": .string(cwd),
        "status": .object(["app": .string("claude-code"), "state": .string("idle")]),
    ]
    store.applySnapshot(seq: 1, terminals: [.object(json)])
    return try #require(store.terminals.first)
}

@MainActor @Test func confirmTitlesAndMessagesNameThePane() throws {
    let t = try pane("t7")
    #expect(PaneConfirm.stop(t).title == "Stop Fix tests?")
    #expect(PaneConfirm.close(t).title == "Close Fix tests?")
    #expect(PaneConfirm.restart(t).title == "Restart Fix tests?")
    #expect(PaneConfirm.stop(t).message.contains("Ctrl-C"))
    // Plain words: the folder, never the address or argv.
    for c in [PaneConfirm.stop(t), .close(t), .restart(t)] {
        #expect(!c.message.contains("t7"))
        #expect(!c.message.contains("/bin/zsh"))
        #expect(c.message.contains("acme-web"))
    }
    #expect(PaneConfirm.restart(t).message == "Ends it, then starts it again in acme-web.")
}

@MainActor @Test func confirmWithoutAFolderSaysNoPlace() throws {
    #expect(PaneConfirm.stop(try pane("t9", cwd: "/")).place == nil)
    #expect(PaneConfirm.stop(try pane("t9", cwd: "")).message == "Sends Ctrl-C.")
}

@MainActor @Test func confirmNamesAShellByWhatRuns() throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [
        try JSONValue(parsing: #"{"address":"t74","state":"live","pid":40,"argv":["/bin/zsh","-l"],"cwd":"/Users/me/Dev/web","foreground":{"pid":41,"argv":["/bin/sleep","100"],"name":"sleep","cwd":"/"}}"#),
    ])
    let t = try #require(store.terminal("t74"))
    #expect(PaneConfirm.close(t).title == "Close sleep 100?")
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    func add(_ s: String) { lock.withLock { log.append(s) } }
    var all: [String] { lock.withLock { log } }
}

@MainActor @Test func stopAndCloseCallWithTheAddress() async throws {
    let calls = Calls()
    var deps = TerminalDeps.noop
    deps.interrupt = { calls.add("interrupt:\($0)"); return "stopped" }
    deps.close = { calls.add("close:\($0)") }
    let t = try pane("t7")
    let stopNotice = try await PaneConfirm.stop(t).run(deps)
    let closeNotice = try await PaneConfirm.close(t).run(deps)
    #expect(calls.all == ["interrupt:t7", "close:t7"])
    #expect(stopNotice == nil && closeNotice == nil)
}

@MainActor @Test func stopThatLeavesItRunningSaysSo() async throws {
    var deps = TerminalDeps.noop
    deps.interrupt = { _ in "still_working" }
    #expect(try await PaneConfirm.stop(try pane("t7")).run(deps) == "Still running.")
}

@MainActor @Test func restartCallsWithTheTerminal() async throws {
    let calls = Calls()
    var deps = TerminalDeps.noop
    deps.restart = { calls.add("restart:\($0.address)") }
    #expect(try await PaneConfirm.restart(try pane("t7")).run(deps) == nil)
    #expect(calls.all == ["restart:t7"])
}

@MainActor @Test func partialRestartNamesTheNewTerminal() async throws {
    var deps = TerminalDeps.noop
    deps.restart = { _ in throw RestartError.partial(newAddress: "t12", underlying: .notFound).surfaced }
    do {
        _ = try await PaneConfirm.restart(try pane("t7")).run(deps)
        Issue.record("expected a throw")
    } catch {
        #expect(TerminalScreenModel.message(error, fallback: "x") == "Started t12, but: This terminal is gone.")
    }
}

private func terminal(_ json: String) throws -> Terminal { try JSONDecoder().decode(Terminal.self, from: Data(json.utf8)) }

@Test func onlyWorkingOrStatuslessLivePanesPoll() throws {
    let working = try terminal(#"{"address":"a","state":"live","status":{"state":"working","app":"claude-code"}}"#)
    let idle = try terminal(#"{"address":"a","state":"live","status":{"state":"idle","app":"claude-code"}}"#)
    let done = try terminal(#"{"address":"a","state":"live","status":{"state":"done","app":"claude-code"}}"#)
    let shell = try terminal(#"{"address":"a","state":"live"}"#)
    let exited = try terminal(#"{"address":"a","state":"exited"}"#)
    #expect(PanePreviewModel.polls(working))
    #expect(PanePreviewModel.polls(shell))
    #expect(!PanePreviewModel.polls(idle))
    #expect(!PanePreviewModel.polls(done))
    #expect(!PanePreviewModel.polls(exited))
}

@MainActor @Test func anUnchangedPreviewIsReadLessOften() async throws {
    let same = Reads(), moving = Reads()
    let still = PanePreviewModel(terminalID: "t1") { _, _ in same.add("r"); return "idle" }
    let busy = PanePreviewModel(terminalID: "t2") { _, _ in moving.add("r"); return "tick \(moving.all.count)" }
    let a = Task { await still.run(every: .milliseconds(20), saving: { false }) }
    let b = Task { await busy.run(every: .milliseconds(20), saving: { false }) }
    try await Task.sleep(for: .milliseconds(600))
    a.cancel(); b.cancel()
    await a.value; await b.value
    // Unchanged: gaps of 1, 2, then 4 ticks, so well under half the reads of one that keeps changing.
    #expect(same.all.count * 2 < moving.all.count)
}
