import Foundation
import Testing
@testable import HerdieCore

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }
    func add(_ call: String) { lock.withLock { _calls.append(call) } }
}

/// Successive `terminal.get` stamps (the last one repeats).
private final class Stamps: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [PromptStamp]
    init(_ list: [PromptStamp]) { self.list = list }
    func next() -> PromptStamp { lock.withLock { list.count > 1 ? list.removeFirst() : list[0] } }
}

private func client(status: String, sendError: String? = nil, statusKind: String? = nil, getError: String? = nil,
                    stamps: Stamps? = nil, started: JSONValue? = nil, screen: String = bashPrompt, record: Recorder) async -> HCClient {
    let ch = FakeChannel { req in
        let method = req["method"]?.stringValue ?? ""
        let params = req["params"] ?? .object([:])
        switch method {
        case "terminal.keys":
            record.add("terminal.keys \((try? (params["keys"] ?? .null).serialized()) ?? "")")
            return reply(req, .object(["turn": .int(4)]))
        default:
            record.add("\(method) \((try? params.serialized()) ?? "")")
        }
        switch method {
        case "terminal.get":
            if let getError { return replyError(req, kind: getError) }
            var st: [String: JSONValue] = ["state": .string(status), "app": .string("claude-code")]
            if let statusKind { st["kind"] = .string(statusKind) }
            var t: [String: JSONValue] = ["address": .string("t1"), "turn": .int(3)]
            if let stamp = stamps?.next() {
                if let ms = stamp.statusMs { t["status_ms"] = .int(Int64(ms)) }
                if let msg = stamp.msg { st["msg"] = .string(msg) }
            }
            t["status"] = .object(st)
            return reply(req, .object(t))
        case "terminal.send":
            if let sendError { return replyError(req, kind: sendError) }
            var r: [String: JSONValue] = ["turn": .int(4)]
            if let started { r["started"] = started }
            return reply(req, .object(r))
        case "terminal.interrupt":
            return reply(req, .object(["key": .string("esc"), "outcome": .string("stopped")]))
        case "terminal.read":
            return reply(req, .object(["text": .string(screen)]))
        default:
            return replyError(req, kind: "unknown_method")
        }
    }
    let client = HCClient(channel: ch)
    await client.start()
    return client
}

/// Screens from claude 2.1.337 (plan 4 spike fixtures).
private let bashPrompt = """
 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and always allow access to /r from this project
   3. Yes, and switch to auto mode · auto mode handles these prompts for you
   4. No

 Esc to cancel · Tab to amend
"""
private let planPrompt = """
 Here is Claude's plan:
 1. Yes, write the file
 2. Run the tests
 ─────────────
  Would you like to proceed?

  ❯ 1. Yes, and use auto mode
    2. Yes, manually approve edits
    3. Tell Claude what to change
       shift+tab to approve with this feedback

  ctrl+g to edit in Vim · ~/.claude/plans/x.md
"""

@Test func allowOnAPlanPressesManualApproveNotAutoMode() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", statusKind: "permission", screen: planPrompt, record: rec))
    try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    #expect(rec.calls.contains("terminal.keys [\"2\"]"))
    #expect(!rec.calls.contains("terminal.keys [\"1\"]"))
}

@Test func allowWithNoPlainYesOnScreenPressesNothing() async throws {
    let rec = Recorder()
    let screen = " ❯ 1. Yes, and use auto mode\n   2. Tell Claude what to change\n"
    let actions = AgentActions(client: await client(status: "blocked", statusKind: "permission", screen: screen, record: rec))
    await #expect(throws: ActionError.other(AgentActions.answerInTerminal)) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func optionsAreTheLastNumberedBlockWithTheCursor() {
    #expect(PromptScreen.parse(planPrompt).rows.map(\.label) == ["Yes, and use auto mode", "Yes, manually approve edits", "Tell Claude what to change"])
    #expect(PromptScreen.allowOnceKey(bashPrompt) == "1")
    #expect(PromptScreen.parse("1. Yes\n2. No\n").rows.isEmpty)   // no cursor: markdown, not a prompt
    #expect(PromptScreen.allowOnceKey(" ❯ 1. Yes, and tell Claude what to do next\n   2. No\n") == nil)
}

/// The fake terminal.get sends no `status_ms` or `msg` unless asked.
private let unstamped = PromptStamp(statusMs: nil, msg: nil)

@Test func approveSendsKeysWhenStillBlockedOnSameRequest() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", record: rec))
    try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    #expect(rec.calls.contains("terminal.keys [\"1\"]"))
}

@Test func approveRefusesWhenNoLongerBlocked() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "working", record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func approveRefusesWhenRequestChanged() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_10") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func unmatchedPromptAllowsOnlyNo() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: nil, prompt: nil), currentPending: { _ in .unknown })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
    try await actions.approve(terminal: "t1", decision: .no, expected: ApprovalExpectation(toolUseID: nil, prompt: nil), currentPending: { _ in .unknown })
    #expect(rec.calls.contains("terminal.keys [\"esc\"]"))
}

@Test func replyMapsBlockedAndFinished() async throws {
    let blocked = AgentActions(client: await client(status: "blocked", sendError: "blocked", record: Recorder()))
    await #expect(throws: ActionError.blocked) { try await blocked.reply(terminal: "t1", text: "hi") }
    let finished = AgentActions(client: await client(status: "idle", sendError: "finished", record: Recorder()))
    await #expect(throws: ActionError.finished) { try await finished.reply(terminal: "t1", text: "hi") }
}

@Test func replySendsTextUnforced() async throws {
    let rec = Recorder()
    try await AgentActions(client: await client(status: "idle", record: rec)).reply(terminal: "t1", text: "ship it")
    #expect(rec.calls.contains { $0.hasPrefix("terminal.send") && $0.contains("ship it") && !$0.contains("force") })
}

@Test func replyReportsWhetherTheTurnStarted() async throws {
    let rec = Recorder()
    #expect(try await AgentActions(client: await client(status: "idle", started: .bool(false), record: rec)).reply(terminal: "t1", text: "hi") == false)
    #expect(try await AgentActions(client: await client(status: "idle", started: .bool(true), record: rec)).reply(terminal: "t1", text: "hi") == true)
    #expect(try await AgentActions(client: await client(status: "idle", started: .null, record: rec)).reply(terminal: "t1", text: "hi") == nil)
    #expect(try await AgentActions(client: await client(status: "idle", record: rec)).reply(terminal: "t1", text: "hi") == nil)
}

@Test func stopReturnsOutcome() async throws {
    let actions = AgentActions(client: await client(status: "working", record: Recorder()))
    #expect(try await actions.stop(terminal: "t1") == "stopped")
}

@Test func errorCopy() {
    #expect(ActionError.blocked.message == "Waiting for approval.")
    #expect(ActionError.finished.message == "This agent has exited.")
    #expect(ActionError.promptChanged.message == "This prompt changed. Showing the latest.")
}

@Test func noWithMismatchedIDIsRefused() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .no, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_10") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test(arguments: ["question", "auth", "plan"]) func nonPermissionPromptIsRefused(kind: String) async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", statusKind: kind, record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func permissionKindIsAllowed() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", statusKind: "permission", record: rec))
    try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    #expect(rec.calls.contains("terminal.keys [\"1\"]"))
}

@Test func getNotFoundMapsToNotFound() async throws {
    let actions = AgentActions(client: await client(status: "blocked", getError: "not_found", record: Recorder()))
    await #expect(throws: ActionError.notFound) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in .named("toolu_9") })
    }
}

@Test func unavailableMaps() async throws {
    let actions = AgentActions(client: await client(status: "idle", sendError: "unavailable", record: Recorder()))
    await #expect(throws: ActionError.unavailable) { try await actions.reply(terminal: "t1", text: "hi") }
}

@Test func actionErrorFromPendingPassesThrough() async throws {
    let actions = AgentActions(client: await client(status: "blocked", record: Recorder()))
    await #expect(throws: ActionError.finished) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in throw ActionError.finished })
    }
}

@Test func cancellationIsNotWrapped() async throws {
    let actions = AgentActions(client: await client(status: "blocked", record: Recorder()))
    await #expect(throws: CancellationError.self) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_9", prompt: unstamped), currentPending: { _ in throw CancellationError() })
    }
}

@Test func closedChannelIsOfflineAndExitedHcIsUnavailable() {
    #expect(ActionError.from(HCError.closed(detail: "EOF")) as? ActionError == .offline)
    #expect(ActionError.offline.message == "Not connected to your Mac. Reconnecting…")
    #expect(ActionError.from(HCError.exited(code: 127, stderr: "hc: not found")) as? ActionError == .unavailable)
}

@Test func otherErrorsGetGenericCopy() {
    struct Weird: Error {}
    let malformed = ActionError.from(HCError.malformed("{bad json")) as? ActionError
    #expect(malformed == .other(ActionError.genericMessage))
    #expect(malformed?.message.contains("bad json") == false)
    #expect(ActionError.from(Weird()) as? ActionError == .other(ActionError.genericMessage))
}

@Test func rpcMessageIsKeptForUnknownKinds() {
    let e = ActionError.from(HCError.rpc(code: -1, message: "terminal is busy", kind: "busy", hint: nil)) as? ActionError
    #expect(e == .other("terminal is busy"))
}

@Test func cancellationPassesThroughFrom() {
    #expect(ActionError.from(CancellationError()) is CancellationError)
}

private let promptA = PromptStamp(statusMs: 2_000_000, msg: "approve Bash: touch a")
private let promptB = PromptStamp(statusMs: 2_005_000, msg: "approve Bash: rm -rf x")

@Test func approveIsBoundToTheShownPrompt() async throws {
    let rec = Recorder()
    let seen = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", stamps: Stamps([promptA]), record: rec))
    try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_a", prompt: promptA),
                              currentPending: { live in seen.add(live.msg ?? ""); return .named("toolu_a") })
    #expect(seen.calls == ["approve Bash: touch a"])          // the re-check resolves against the live prompt
    #expect(rec.calls.contains("terminal.keys [\"1\"]"))
}

@Test func approveRefusesANewerPromptThanTheOneShown() async throws {
    // The sheet showed A; the Mac now asks B. Even a re-check that still names A's call types nothing.
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", stamps: Stamps([promptB]), record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_a", prompt: promptA),
                                  currentPending: { _ in .named("toolu_a") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func approveRefusesAPromptThatChangesDuringTheRecheck() async throws {
    let rec = Recorder()
    let actions = AgentActions(client: await client(status: "blocked", stamps: Stamps([promptA, promptB]), record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_a", prompt: promptA),
                                  currentPending: { _ in .named("toolu_a") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}

@Test func approveRefusesTheSameMessageAtANewTime() async throws {
    let rec = Recorder()
    let again = PromptStamp(statusMs: 2_009_000, msg: promptA.msg)
    let actions = AgentActions(client: await client(status: "blocked", stamps: Stamps([again]), record: rec))
    await #expect(throws: ActionError.promptChanged) {
        try await actions.approve(terminal: "t1", decision: .yes, expected: ApprovalExpectation(toolUseID: "toolu_a", prompt: promptA),
                                  currentPending: { _ in .named("toolu_a") })
    }
    #expect(!rec.calls.contains { $0.hasPrefix("terminal.keys") })
}
