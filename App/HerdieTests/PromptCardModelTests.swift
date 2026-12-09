import Foundation
import Synchronization
import Testing
@testable import Herdie
@testable import HerdieCore

private func terminalJSON(kind: String, msg: String, statusMs: Int = 2_000_000) -> String {
    #"{"address":"t1","state":"live","turn":1,"status_ms":\#(statusMs),"status":{"state":"blocked","app":"claude-code","kind":"\#(kind)","msg":"\#(msg)"},"foreground":{"pid":42,"argv":["claude"]}}"#
}

private func toolLine(_ id: String, _ name: String, _ input: String) -> String {
    #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":""# + id + #"","name":""# + name + #"","input":"# + input + "}]}}\n"
}

private let planInput = ##"{"plan":"# Plan\n\n1. Write hi.txt\n","planFilePath":"/h/.claude/plans/p.md"}"##
private let colourInput = #"{"questions":[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Red"},{"label":"Green"}]}]}"#
private let planScreen = """
   Would you like to proceed?
   ❯ 1. Yes, and use auto mode
     2. Yes, manually approve edits
     3. Tell Claude what to change
        shift+tab to approve with this feedback
"""
private let bashScreen = """
 Bash command
 python3 -c 1

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don’t ask again for: python3 *
   3. No

 Esc to cancel · Tab to amend
"""

private final class Runs: @unchecked Sendable {
    let lock = NSLock()
    var runs: [PromptRun] = []
    var rechecked: [LiveCall] = []
    var fail: Error?
    /// Each run waits this long after its re-check (overlap tests).
    var hold: Duration = .zero
    var sends = 0
    var approves = 0
    /// What each plain Allow/Deny was bound to, and its re-check.
    var approved: [ApprovalExpectation] = []
    var approveRechecks: [LiveCall] = []
    /// While true, screen reads wait (a read in flight while the prompt changes).
    var holdScreen = false
    /// Replaces the model's screen from now on (a prompt block that changed between card and tap).
    var screen: String?
    var store: HerdrStore?
}

@MainActor private func model(kind: String, msg: String, line: String, screen: String, runs: Runs,
                              sendHold: Duration = .zero) async throws -> ChatModel {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, line)
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: terminalJSON(kind: kind, msg: msg))])
    var d = ChatDeps(locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
                     source: src,
                     send: { _, _ in
                         runs.lock.withLock { runs.sends += 1 }
                         try await Task.sleep(for: sendHold)
                         return nil
                     },
                     stop: { _ in "" },
                     approve: { _, _, expected, pending in
                         runs.lock.withLock { runs.approves += 1; runs.approved.append(expected) }
                         if let prompt = expected.prompt {
                             let live = try await pending(prompt)
                             runs.lock.withLock { runs.approveRechecks.append(live) }
                         }
                         try await Task.sleep(for: runs.lock.withLock { runs.hold })
                     })
    d.runner = StatusRunner()
    d.screen = { _ in
        while runs.lock.withLock({ runs.holdScreen }) { try await Task.sleep(for: .milliseconds(5)) }
        return runs.lock.withLock { runs.screen } ?? screen
    }
    d.answer = { _, run, pending in
        let id = try await pending(run.expected.prompt ?? PromptStamp(statusMs: nil, msg: nil))
        runs.lock.withLock { runs.runs.append(run); runs.rechecked.append(id) }
        try await Task.sleep(for: runs.lock.withLock { runs.hold })
        if let error = runs.lock.withLock({ runs.fail }) { throw error }
    }
    runs.store = store
    let m = ChatModel(terminalID: "t1", store: store, deps: d)
    await m.refresh()
    await m.refreshSubagents(tails: .unfinished)
    await m.prompts.readScreen()
    return m
}

@MainActor private func planModel(_ runs: Runs, sendHold: Duration = .zero) async throws -> ChatModel {
    try await model(kind: "permission", msg: "approve plan", line: toolLine("toolu_plan", "ExitPlanMode", planInput),
                    screen: planScreen, runs: runs, sendHold: sendHold)
}

@MainActor private func until(_ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(condition())
}

@MainActor @Test func planCardComesFromTheCallAndTheScreen() async throws {
    let m = try await planModel(Runs())
    guard case .plan(let plan) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(plan.approveRow == 2 && plan.autoRow == 1 && plan.reviseRow == 3)
    #expect(m.prompts.bar.title == "Plan to review")
    #expect(m.blockedKind == "permission")
}

@MainActor @Test func approvePlanIsBoundToTheCallAndTheRow() async throws {
    let runs = Runs()
    let m = try await planModel(runs)
    #expect(await m.prompts.perform(.approvePlan))
    let run = try #require(runs.runs.first)
    #expect(run.steps == [PromptStep(check: .row(2, PlanPrompt.approveLabel, prefix: true), input: .keys(["2"]))])
    #expect(run.statusKind == "permission")
    #expect(run.expected == ApprovalExpectation(toolUseID: "toolu_plan", prompt: PromptStamp(statusMs: 2_000_000, msg: "approve plan")))
    #expect(runs.rechecked == [.named("toolu_plan")])
    #expect(m.answerNote?.text == "Plan approved")
    #expect(!m.prompts.isAnswering)
}

@MainActor @Test func partwayStopFallsBackToTerminal() async throws {
    let runs = Runs()
    runs.fail = PromptDriveError.mismatch(sent: 1)
    let m = try await planModel(runs)
    #expect(!(await m.prompts.perform(.revisePlan("Add tests"))))
    let run = try #require(runs.runs.first)
    #expect(m.prompts.error == PromptDriveError.mismatch(sent: 1).message(for: run))
    #expect(m.prompts.error == "Stopped partway.")
    #expect(m.prompts.card == .fallback(lines: PromptScreen.parse(planScreen).lines, canCancel: true))
    // Cancel from the fallback is Esc, still bound to the same prompt.
    runs.fail = nil
    #expect(await m.prompts.perform(.cancel))
    #expect(runs.runs.last?.steps == PromptSteps.escape)
    #expect(runs.runs.last?.expected == run.expected)
}

@MainActor @Test func aStopBeforeAnyKeySaysNothingWasSent() async throws {
    let runs = Runs()
    runs.fail = PromptDriveError.mismatch(sent: 0)
    let m = try await planModel(runs)
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(m.prompts.error == "Nothing was sent.")
    // Nothing was pressed: the card stays as it was, not stranded in the read-only fallback.
    guard case .plan = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

// MARK: The plan file (a Revise edits it in parallel with ExitPlanMode: `input.plan` is stale)

private let newerPlan = "# Plan\n\n1. Write hi.txt\n2. Read it back\n3. Delete it\n"

@MainActor @Test func planCardShowsThePlanFileNotTheStaleInput() async throws {
    let runs = Runs()
    let m = try await planModel(runs)
    let paths = Mutex<[String]>([])
    m.prompts.readFile = { path in paths.withLock { $0.append(path) }; return newerPlan }
    await m.prompts.readScreen()
    guard case .plan(let plan) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(plan.markdown == newerPlan)
    #expect(paths.withLock { $0 } == ["/h/.claude/plans/p.md"])
    #expect(await m.prompts.perform(.approvePlan))
    #expect(runs.runs.first?.plan == PlanBinding(path: "/h/.claude/plans/p.md", text: newerPlan))
}

@MainActor @Test func approveIsBoundToThePlanShownEvenBeforeTheFileIsRead() async throws {
    let runs = Runs()
    let m = try await planModel(runs)
    #expect(await m.prompts.perform(.approvePlan))
    #expect(runs.runs.first?.plan == PlanBinding(path: "/h/.claude/plans/p.md", text: "# Plan\n\n1. Write hi.txt\n"))
}

@MainActor @Test func aPlanThatChangedShowsTheNewPlanAndSendsNothing() async throws {
    let runs = Runs()
    runs.fail = PromptDriveError.planChanged(current: newerPlan)
    let m = try await planModel(runs)
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(m.prompts.error == "The plan changed. Check it again.")
    guard case .plan(let plan) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(plan.markdown == newerPlan)
    // The next Approve is bound to the plan now shown.
    runs.fail = nil
    #expect(await m.prompts.perform(.approvePlan))
    #expect(runs.runs.last?.plan?.text == newerPlan)
}

@MainActor @Test func aPlanFileThatChangesDuringTheTapReadIsNotAnswered() async throws {
    let runs = Runs()
    let m = try await planModel(runs)
    m.prompts.readFile = { _ in newerPlan }
    // The card on show is the input's plan; the read before the keys finds the file changed.
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(runs.runs.isEmpty)
    #expect(m.prompts.error == "The plan changed. Check it again.")
    guard case .plan(let plan) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(plan.markdown == newerPlan)
}

@MainActor @Test func anUnreadablePlanFileIsAnsweredOnTheMac() async throws {
    let runs = Runs()
    runs.fail = PromptDriveError.planChanged(current: nil)
    let m = try await planModel(runs)
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(m.prompts.error == "Can't read the plan. Open Terminal.")
    guard case .fallback = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

@MainActor @Test func questionAnswerRunsWithQuestionKind() async throws {
    let runs = Runs()
    let m = try await model(kind: "question", msg: "answer: Which colour? (Red · Green)", line: toolLine("toolu_q", "AskUserQuestion", colourInput),
                            screen: " ☐ Colour\nWhich colour?\n❯ 1. Red\n  2. Green\n  3. Type something.\n  4. Chat about this\n", runs: runs)
    guard case .question = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(m.prompts.bar.title == "Claude asks")
    #expect(await m.prompts.perform(.answer([.option(2)])))
    #expect(runs.runs.first?.statusKind == "question")
    #expect(runs.runs.first?.steps.map(\.input) == [.keys(["2"])])
}

@MainActor @Test func aQuestionWithoutAChatRowOffersNoChat() async throws {
    // 2.1.339+: no "Chat about this" row. Not offered, and a stale tap sends nothing and strands nothing.
    let runs = Runs()
    let m = try await model(kind: "question", msg: "answer: Which colour? (Red · Green)", line: toolLine("toolu_q", "AskUserQuestion", colourInput),
                            screen: " ☐ Colour\nWhich colour?\n❯ 1. Red\n  2. Green\n  3. Type something.\n", runs: runs)
    #expect(PromptSteps.make(.chatAboutQuestion, card: m.prompts.card, screen: m.prompts.currentScreen) == nil)
    #expect(!(await m.prompts.perform(.chatAboutQuestion)))
    #expect(runs.runs.isEmpty)
    guard case .question = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

@MainActor @Test func unknownPromptOffersNoKeys() async throws {
    let runs = Runs()
    let m = try await model(kind: "trust", msg: "Do you trust this folder?", line: "", screen: " Do you trust this folder?\n ❯ 1. Yes\n   2. No\n", runs: runs)
    #expect(m.prompts.card == .fallback(lines: [" Do you trust this folder?", " ❯ 1. Yes", "   2. No"], canCancel: false))
    #expect(!(await m.prompts.perform(.cancel)))
    #expect(runs.runs.isEmpty)
    #expect(m.prompts.error == PromptCardModel.cantAnswer)
    #expect(m.prompts.bar.title == "Needs you")
}

@MainActor @Test func allowNoteRunIsBoundToTheCall() async throws {
    let runs = Runs()
    let m = try await model(kind: "permission", msg: "approve Bash: python3 -c 1", line: toolLine("toolu_b", "Bash", #"{"command":"python3 -c 1"}"#),
                            screen: bashScreen, runs: runs)
    guard case .permission(_, let notes) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    #expect(notes == PermissionNotes(allow: true, deny: true))
    #expect(m.prompts.bar.title == "Needs your approval")
    #expect(await m.prompts.perform(.allowWithNote("x")))
    let run = try #require(runs.runs.first)
    #expect(run.steps == [
        PromptStep(check: .all([.amendable, .highlighted(1), .row(1, "Yes", prefix: false)]), input: .keys(["tab"])),
        PromptStep(check: .all([.highlighted(1), .row(1, PromptSteps.amendYes, prefix: true)]), input: .text("x")),
    ])
    #expect(run.statusKind == "permission")
    #expect(run.expected == ApprovalExpectation(toolUseID: "toolu_b", prompt: PromptStamp(statusMs: 2_000_000, msg: "approve Bash: python3 -c 1")))
    #expect(runs.rechecked == [.named("toolu_b")])
    #expect(m.answerNote?.text == "Allowed · note sent")
}

// MARK: One in-flight gate (P-19)

@MainActor @Test func approveRefusesWhileACardRuns() async throws {
    let runs = Runs()
    runs.hold = .milliseconds(300)
    let m = try await planModel(runs)
    let card = Task { await m.prompts.perform(.approvePlan) }
    try await until { m.prompts.isAnswering }
    #expect(!(await m.approve(.yes)))
    #expect(runs.lock.withLock { runs.approves } == 0)
    #expect(await card.value)
}

@MainActor @Test func aCardRefusesWhileApproveRuns() async throws {
    let runs = Runs()
    runs.hold = .milliseconds(300)
    let m = try await planModel(runs)
    let plain = Task { await m.approve(.yes) }
    try await until { m.isAnswering }
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(runs.runs.isEmpty)
    #expect(await plain.value)
}

@MainActor @Test func aCardRunHoldsKeysSendsAndRetries() async throws {
    let runs = Runs()
    runs.hold = .milliseconds(300)
    let m = try await planModel(runs)
    #expect(!m.isRunningPromptCard)
    let card = Task { await m.prompts.perform(.approvePlan) }
    try await until { m.prompts.isAnswering }
    #expect(m.isRunningPromptCard)
    #expect(!m.canActOnStale(UUID()))
    m.draft = "hi"
    await m.send()
    #expect(runs.lock.withLock { runs.sends } == 0)
    #expect(m.draft == "hi")
    #expect(await card.value)
    #expect(!m.isRunningPromptCard)
}

@MainActor @Test func aCardRefusesWhileASendIsInFlight() async throws {
    let runs = Runs()
    let m = try await planModel(runs, sendHold: .milliseconds(300))
    m.draft = "hi"
    let send = Task { await m.send() }
    try await until { m.isSending }
    #expect(!(await m.prompts.perform(.approvePlan)))
    #expect(runs.runs.isEmpty)
    await send.value
}

// MARK: A run is bound to the prompt the user tapped on

/// Prompt B replaces A while the tap's screen read is in flight: nothing is answered, Esc included.
@MainActor @Test func aPromptReplacedDuringTheReadIsNotAnswered() async throws {
    for action in [PromptAction.approvePlan, .cancel] {
        let runs = Runs()
        let m = try await planModel(runs)
        let a = try #require(m.shownPrompt)
        runs.lock.withLock { runs.holdScreen = true }
        let card = Task { await m.prompts.perform(action) }
        try await until { m.prompts.isAnswering }
        let store = try #require(runs.store)
        store.applySnapshot(seq: 2, terminals: [try JSONValue(parsing: terminalJSON(kind: "permission", msg: "approve plan", statusMs: 3_000_000))])
        m.syncAgent()
        #expect(m.shownPrompt != a)
        runs.lock.withLock { runs.holdScreen = false }
        #expect(!(await card.value))
        await m.prompts.readScreen()                       // B's screen, read after the tap
        #expect(runs.runs.isEmpty, "\(action)")
        #expect(m.prompts.error == ActionError.promptChanged.message, "\(action)")
        #expect(!m.prompts.isAnswering)
    }
}

/// The view passes the prompt it showed: a tap on an older one is refused at once.
@MainActor @Test func aTapForAnOlderPromptIsRefused() async throws {
    let runs = Runs()
    let m = try await planModel(runs)
    let old = PromptStamp(statusMs: 1_000_000, msg: "approve plan")
    #expect(!(await m.prompts.perform(.cancel, shown: old)))
    #expect(runs.runs.isEmpty)
    #expect(m.prompts.error == ActionError.promptChanged.message)
    #expect(await m.prompts.perform(.cancel, shown: m.shownPrompt))
    #expect(runs.runs.count == 1)
}

@Suite struct PermissionNoteRuleTests {
    @Test func aHiddenFieldsNoteNeverCounts() {
        let rule = PermissionNoteRule(typed: "use tabs", notes: PermissionNotes(allow: false, deny: false))
        #expect(!rule.hasNote)
        #expect(rule.note.isEmpty)
        #expect(rule.offers(.yes) && rule.offers(.no))
    }

    @Test func aNoteHoldsBackOnlyTheDecisionThatCantTakeIt() {
        let rule = PermissionNoteRule(typed: "use\ntabs", notes: PermissionNotes(allow: true, deny: false))
        #expect(rule.note == "use tabs")
        #expect(rule.offers(.yes))
        #expect(!rule.offers(.no))
        let both = PermissionNoteRule(typed: "x", notes: PermissionNotes(allow: true, deny: true))
        #expect(both.offers(.yes) && both.offers(.no))
    }

    @Test func aBlankNoteHoldsNothingBack() {
        let rule = PermissionNoteRule(typed: "  \n ", notes: PermissionNotes(allow: true, deny: false))
        #expect(!rule.hasNote)
        #expect(rule.offers(.no))
    }
}

// MARK: A call Claude Code hasn't written yet (Task 10 fix 1)

/// The bottom of the live e2e screen (`e2e-parallel-1.txt`, claude 2.1.339), verbatim: Write p2.txt asked in parallel
/// with `ls`, whose message isn't in the transcript until both are answered.
private let parallelScreen = """
⏺ Write(p2.txt)

  Listing files in current directory
  ⎿  $ ls













────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
 Create file
 p2.txt

╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
  1 hi
╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

 Do you want to create p2.txt?
 ❯ 1. Yes
   2. Yes, and switch to accept edits (auto-approve file edits and common file commands) for this session (shift+tab)
   3. No

 Tab to amend · ctrl+x r to report unwanted prompt · Esc to cancel
───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────── create-plan-out-file ─
"""
private let parallelMsg = "approve Write: /Users/neel/Dev/herdie/.worktrees/_bench/plan5/e2e/p2.txt"
private let userOnly = #"{"type":"user","uuid":"u1","message":{"role":"user","content":"In ONE message, call two tools in parallel."}}"#

@MainActor @Test func aCallNotYetWrittenGetsTheScreenBoundCardNotTheFallback() async throws {
    let runs = Runs()
    let m = try await model(kind: "permission", msg: parallelMsg, line: userOnly + "\n", screen: parallelScreen, runs: runs)
    #expect(m.pendingApproval == nil)
    #expect(m.noOpenCall)
    // While the transcript may still catch up: reading. Once reading gives up: the card, not the fallback.
    m.updatePromptRead(now: .now + PromptRead.giveUpAfter + .seconds(1))
    #expect(!m.isReadingPrompt)
    guard case .permission(let prompt, let notes) = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
    let call = try #require(prompt.unwritten)
    #expect(call.tool == "Write" && call.detail == "/Users/neel/Dev/herdie/.worktrees/_bench/plan5/e2e/p2.txt")
    #expect(prompt.decisions == [.yes, .no])
    #expect(prompt.screenLines.contains { $0.contains("Do you want to create p2.txt?") })
    #expect(notes == PermissionNotes(allow: true, deny: true))
    #expect(m.prompts.bar.title == "Needs your approval")

    // Allow is bound to the prompt and the block the card showed, and re-checks that no call is open.
    #expect(call.block.contains("1 hi"))
    #expect(await m.approve(.yes, unwritten: call))
    let stamp = PromptStamp(statusMs: 2_000_000, msg: parallelMsg)
    #expect(runs.lock.withLock { runs.approved } == [ApprovalExpectation(toolUseID: nil, prompt: stamp, unwritten: call)])
    #expect(runs.lock.withLock { runs.approveRechecks } == [.noneOpen])
}

@MainActor @Test func aNoteOnTheScreenBoundCardRunsBoundToTheScreen() async throws {
    let runs = Runs()
    let m = try await model(kind: "permission", msg: parallelMsg, line: userOnly + "\n", screen: parallelScreen, runs: runs)
    m.updatePromptRead(now: .now + PromptRead.giveUpAfter + .seconds(1))
    let call = try #require(m.prompts.card.unwritten)
    #expect(await m.prompts.perform(.denyWithNote("not now"), unwritten: call))
    let run = try #require(runs.runs.first)
    #expect(run.expected == ApprovalExpectation(toolUseID: nil, prompt: PromptStamp(statusMs: 2_000_000, msg: parallelMsg), unwritten: call))
    #expect(run.steps.allSatisfy { if case .all(let checks) = $0.check { checks.contains(.detail(call)) } else { false } })
    #expect(runs.rechecked == [.noneOpen])
}

@MainActor @Test func anOpenCallKeepsTheFallback() async throws {
    let runs = Runs()
    let m = try await model(kind: "permission", msg: parallelMsg, line: toolLine("toolu_ls", "Bash", #"{"command":"ls"}"#),
                            screen: parallelScreen, runs: runs)
    m.updatePromptRead(now: .now + PromptRead.giveUpAfter + .seconds(1))
    #expect(!m.noOpenCall)
    guard case .fallback = m.prompts.card else { Issue.record("\(m.prompts.card)"); return }
}

@MainActor @Test func aBlockThatChangedBetweenCardAndTapSendsNothing() async throws {
    let runs = Runs()
    let m = try await model(kind: "permission", msg: parallelMsg, line: userOnly + "\n", screen: parallelScreen, runs: runs)
    m.updatePromptRead(now: .now + PromptRead.giveUpAfter + .seconds(1))
    let shown = try #require(m.prompts.card.unwritten)
    // Same stamp, same msg; the Mac's block now reads otherwise.
    runs.lock.withLock { runs.screen = parallelScreen.replacingOccurrences(of: "  1 hi", with: "  1 bye") }
    await m.prompts.readScreen()
    #expect(m.prompts.card.unwritten != shown)
    #expect(!(await m.approve(.yes, unwritten: shown)))
    #expect(!(await m.approve(.no, unwritten: shown)))
    #expect(m.approveError == ActionError.promptChanged.message)
    #expect(!(await m.prompts.perform(.allowWithNote("x"), unwritten: shown)))
    #expect(m.prompts.error == ActionError.promptChanged.message)
    #expect(!(await m.prompts.perform(.cancel, unwritten: shown)))
    #expect(m.prompts.error == ActionError.promptChanged.message)
    #expect(runs.lock.withLock { runs.approves } == 0)
    #expect(runs.runs.isEmpty)
    // A screen-bound card shown, a named call now: refused too.
    #expect(!(await m.approve(.yes, unwritten: m.prompts.card.unwritten.map { var c = $0; c.block = ["other"]; return c })))
}
