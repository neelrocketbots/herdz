import Foundation
import Synchronization
import Testing
@testable import HerdieCore

/// A fake Mac for prompt runs: `terminal.get` answers its status, `terminal.read` walks `screens` (the last one
/// repeats), and keys or sends can move it on.
private final class Mac: @unchecked Sendable {
    private let lock = NSLock()
    private var screens: [String]
    private var status: [String: JSONValue]
    private var statusMs: Int64
    init(screens: [String], state: String = "blocked", kind: String = "permission", msg: String = "approve plan") {
        self.screens = screens
        status = ["state": .string(state), "kind": .string(kind), "msg": .string(msg), "app": .string("claude-code")]
        statusMs = 5_000
    }
    func screen() -> String { lock.withLock { screens.count > 1 ? screens.removeFirst() : screens[0] } }
    func terminal() -> JSONValue { lock.withLock { .object(["address": .string("t1"), "status": .object(status), "status_ms": .int(statusMs)]) } }
    func newPrompt() { lock.withLock { statusMs += 1 } }
    func answeredOnTheMac() { lock.withLock { status["state"] = .string("working"); statusMs += 1 } }
}

private func actions(_ mac: Mac, _ log: CallLog, onInput: (@Sendable () -> Void)? = nil,
                     onRead: (@Sendable () -> Void)? = nil, inputFails: String? = nil,
                     planFile: (@Sendable () -> String?)? = nil) async -> AgentActions {
    AgentActions(client: await recordingClient(log) { method, _ in
        switch method {
        case "file.read":
            guard let text = planFile?() else { return .fail("not_found") }
            return .ok(.object(["first": .int(1), "last": .int(1), "lines": .int(1), "text": .string(text)]))
        case "terminal.get": return .ok(mac.terminal())
        case "terminal.read": defer { onRead?() }; return .ok(.object(["text": .string(mac.screen())]))
        case "terminal.keys", "terminal.send":
            if let inputFails { return .fail(inputFails) }
            onInput?(); return .ok(.object(["turn": .int(4)]))
        default: return .fail("unknown_method")
        }
    })
}

private let shown = PromptStamp(statusMs: 5_000, msg: "approve plan")
private func run(_ steps: [PromptStep], id: String? = "toolu_plan", kind: String? = "permission",
                 plan: PlanBinding? = nil) -> PromptRun {
    PromptRun(statusKind: kind, expected: ApprovalExpectation(toolUseID: id, prompt: shown), steps: steps, plan: plan)
}
private let noPause: @Sendable (Duration) async throws -> Void = { _ in }
private let approve = PromptStep(check: .row(2, PlanPrompt.approveLabel, prefix: true), input: .keys(["2"]))
private let revise = [PromptStep(check: .row(3, PlanPrompt.reviseLabel, prefix: true), input: .keys(["3"])),
                      PromptStep(check: .all([.row(3, PlanPrompt.reviseLabel, prefix: true), .highlighted(3)]), input: .text("Add a test step"))]

@Test func keysGoOnlyOnceTheScreenShowsTheExpectedRow() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-write-after1.txt"), try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    try await actions(mac, log).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    #expect(log.methods.filter { $0 == "terminal.read" }.count == 2)
    #expect(log.params("terminal.keys").map { $0["keys"] } == [.array([.string("2")])])
    #expect(Array(log.methods.suffix(2)) == ["terminal.get", "terminal.keys"])     // a fresh get right before the key
}

@Test func nothingIsSentWhenTheScreenNeverMatches() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-write-after1.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 0)) {
        try await actions(mac, log).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys") && !log.methods.contains("terminal.send"))
    #expect(log.methods.filter { $0 == "terminal.read" }.count == PromptDriver.checks)
}

@Test func aRunThatStopsPartwaySaysHowFarItGot() async throws {
    // The Mac never shows row 3 focused: the digit went, the text must not.
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log).answer(terminal: "t1", run: run(revise), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.params("terminal.keys").count == 1)
    #expect(log.params("terminal.send").isEmpty)
}

@Test func textIsTypedWithForce() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt"), try Fixture.text("prompt-plan-approval-3.txt")])
    let log = CallLog()
    try await actions(mac, log).answer(terminal: "t1", run: run(revise), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    let send = try #require(log.params("terminal.send").first)
    #expect(send["text"] == .string("Add a test step"))
    #expect(send["force"] == .bool(true))
}

@Test func aNewPromptMidRunStopsTheRun() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt"), try Fixture.text("prompt-plan-approval-3.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log, onInput: { mac.newPrompt() })
            .answer(terminal: "t1", run: run(revise), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.params("terminal.send").isEmpty)
}

@Test func notBlockedSendsNothing() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")], state: "idle")
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
    #expect(!log.methods.contains("terminal.read"))
}

@Test func anotherKindSendsNothing() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")], kind: "question")
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func theCallMustStillBeTheOneShown() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_other") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func onlyEscapeGoesWithoutANamedCall() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: run([approve], id: nil), currentPending: { _ in .unknown }, pause: noPause)
    }
    try await actions(mac, log).answer(terminal: "t1", run: run(PromptSteps.escape, id: nil), currentPending: { _ in .unknown }, pause: noPause)
    #expect(log.params("terminal.keys").map { $0["keys"] } == [.array([.string("esc")])])
    #expect(!log.methods.contains("terminal.read"))                // Esc needs no screen check
}

@Test func aRunWithoutAStampSendsNothing() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    let unstamped = PromptRun(statusKind: "permission", expected: ApprovalExpectation(toolUseID: "toolu_plan", prompt: nil), steps: [approve])
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: unstamped, currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    let escape = PromptRun(statusKind: nil, expected: ApprovalExpectation(toolUseID: nil, prompt: nil), steps: PromptSteps.escape)
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: escape, currentPending: { _ in .unknown }, pause: noPause)
    }
    #expect(log.methods.isEmpty)
}

@Test func escapeStillNeedsTheSamePrompt() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    mac.newPrompt()
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).answer(terminal: "t1", run: run(PromptSteps.escape, id: nil), currentPending: { _ in .unknown }, pause: noPause)
    }
    let idle = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")], state: "idle")
    await #expect(throws: ActionError.promptChanged) {
        try await actions(idle, log).answer(terminal: "t1", run: run(PromptSteps.escape, id: nil), currentPending: { _ in .unknown }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func theScreenIsPolledAtTheDriverPace() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-write-after1.txt")])
    let pauses = Pauses()
    await #expect(throws: PromptDriveError.mismatch(sent: 0)) {
        try await actions(mac, CallLog()).answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") },
                                                 pause: { pauses.add($0) })
    }
    #expect(pauses.all == Array(repeating: PromptDriver.poll, count: PromptDriver.checks - 1))
}

@Test func aStopPartwaySaysHowManyAnswersWent() {
    let q = { (n: Int, text: String) in
        PromptStep(check: .all([.question(text), .row(1, "A", prefix: false)]), input: .keys(["1"]), answer: n)
    }
    let review = PromptStep(check: .all([.review([]), .row(1, "Submit answers", prefix: false)]), input: .keys(["1"]), answer: 2)
    let questions = run([q(0, "One?"), q(1, "Two?"), q(1, "Two?"), review], kind: "question")
    #expect(PromptDriveError.mismatch(sent: 0).message(for: questions) == "Nothing was sent.")
    #expect(PromptDriveError.mismatch(sent: 1).message(for: questions) == "Stopped after answering 1 of 2.")
    #expect(PromptDriveError.mismatch(sent: 2).message(for: questions) == "Stopped after answering 1 of 2.")
    // Only the review step is left: the answers are typed but not submitted.
    #expect(PromptDriveError.mismatch(sent: 3).message(for: questions) == "Answers entered, not submitted.")
    #expect(PromptDriveError.mismatch(sent: 1).message(for: run(revise)) == "Stopped partway.")
}

private final class Pauses: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Duration] = []
    func add(_ d: Duration) { lock.withLock { items.append(d) } }
    var all: [Duration] { lock.withLock { items } }
}

@Test func aKeyThatFailsMayHaveGone() async throws {
    // hc errors on the first key: it may still have landed, so the run can't report "nothing sent".
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log, inputFails: "unavailable")
            .answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.params("terminal.keys").count == 1)
}

@Test func cancellingAfterTheFirstKeySaysHowFarItGot() async throws {
    // Row 3 never shows focused, so step 2 polls; the pause is cancelled there.
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log).answer(terminal: "t1", run: run(revise), currentPending: { _ in .named("toolu_plan") },
                                           pause: { _ in throw CancellationError() })
    }
    #expect(log.params("terminal.keys").count == 1)
    #expect(log.params("terminal.send").isEmpty)
}

@Test func aNewPromptWhilePollingSendsNothing() async throws {
    // The screen matches only on the second read, after the status_ms moved on.
    let mac = Mac(screens: [try Fixture.text("prompt-write-after1.txt"), try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log, onRead: { mac.newPrompt() })
            .answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    // The get after the first, mismatching read already sees the new prompt: no second read.
    #expect(log.methods.filter { $0 == "terminal.read" }.count == 1)
    #expect(!log.methods.contains("terminal.keys") && !log.methods.contains("terminal.send"))
}

// MARK: The plan file (a Revise edits it in parallel with ExitPlanMode: `input.plan` can be stale)

private let shownPlan = PlanBinding(path: "/Users/me/.claude/plans/p.md", text: "# Plan\n1. a\n2. b\n")

@Test func approveGoesOnlyWhileThePlanFileIsThePlanShown() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    try await actions(mac, log, planFile: { "# Plan\n1. a\n2. b\n" })
        .answer(terminal: "t1", run: run([approve], plan: shownPlan), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    #expect(log.params("file.read").map { $0["path"] } == [.string("/Users/me/.claude/plans/p.md")])
    #expect(log.params("terminal.keys").count == 1)
    // The file is read after the screen matched, before the last get and the key.
    #expect(Array(log.methods.suffix(3)) == ["file.read", "terminal.get", "terminal.keys"])
}

@Test func aChangedPlanFileRefusesAndGivesTheNewPlan() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    let newer = "# Plan\n1. a\n2. b\n3. c\n"
    await #expect(throws: PromptDriveError.planChanged(current: newer)) {
        try await actions(mac, log, planFile: { newer })
            .answer(terminal: "t1", run: run([approve], plan: shownPlan), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func anUnreadablePlanFileRefuses() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.planChanged(current: nil)) {
        try await actions(mac, log, planFile: { nil })
            .answer(terminal: "t1", run: run([approve], plan: shownPlan), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func aPlanThatChangesMidReviseStopsBeforeTheText() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt"), try Fixture.text("prompt-plan-approval-3.txt")])
    let log = CallLog()
    let file = Mutex("# Plan\n1. a\n2. b\n")
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log, onInput: { file.withLock { $0 = "# Plan\n1. z\n" } }, planFile: { file.withLock { $0 } })
            .answer(terminal: "t1", run: run(revise, plan: shownPlan), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.params("terminal.send").isEmpty)
}

@Test func planChangedSaysSo() {
    let r = run([approve], plan: shownPlan)
    #expect(PromptDriveError.planChanged(current: "# x").message(for: r) == "The plan changed. Check it again.")
    #expect(PromptDriveError.planChanged(current: nil).message(for: r) == "Can't read the plan. Open Terminal.")
}

@Test func anAnswerGivenOnTheMacStopsTheWaitAtOnce() async throws {
    // The user answered on the Mac: the screen never shows the row again. Seen on the first get, not after 6 s.
    let mac = Mac(screens: [try Fixture.text("prompt-write-after1.txt")])
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log, onRead: { mac.answeredOnTheMac() })
            .answer(terminal: "t1", run: run([approve]), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.methods.filter { $0 == "terminal.read" }.count == 1)
    #expect(!log.methods.contains("terminal.keys"))
}

@Test func aPromptAnsweredOnTheMacMidRunSaysHowFarItGot() async throws {
    let mac = Mac(screens: [try Fixture.text("prompt-plan-approval.txt")])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log, onInput: { mac.answeredOnTheMac() })
            .answer(terminal: "t1", run: run(revise), currentPending: { _ in .named("toolu_plan") }, pause: noPause)
    }
    #expect(log.params("terminal.send").isEmpty)
}
