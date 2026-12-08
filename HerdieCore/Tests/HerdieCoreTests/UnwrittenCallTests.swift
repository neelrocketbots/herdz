import Foundation
import Testing
@testable import HerdieCore

// Task 10 fix 1: claude 2.1.339 writes an assistant message holding parallel `tool_use`s only once the whole batch is
// answered. Its permission prompt blocks with no open call in the transcript; the screen is the live one from the e2e.

private let msg = "approve Write: /Users/neel/Dev/herdie/.worktrees/_bench/plan5/e2e/p2.txt"
private let msgMs: UInt64 = 7_000
private let shownStamp = PromptStamp(statusMs: msgMs, msg: msg)

private func parallelText() throws -> String { try Fixture.text("prompt-v339-parallel-write.txt") }
private func parallel() throws -> PromptScreen { PromptScreen.parse(try parallelText()) }
private func edited(_ change: (String) -> String) throws -> String { change(try parallelText()) }
/// Row 1 offers more than a one-time yes.
private func rowOneNotYes() throws -> String {
    try edited { $0.replacingOccurrences(of: "❯ 1. Yes\n", with: "❯ 1. Yes, allow all edits during this session\n") }
}
/// The same prompt with the cursor on No.
private func cursorOnNo() throws -> String {
    try edited { $0.replacingOccurrences(of: " ❯ 1. Yes\n", with: "   1. Yes\n").replacingOccurrences(of: "   3. No\n", with: " ❯ 3. No\n") }
}
/// Another file's prompt.
private func otherFile() throws -> String { try edited { $0.replacingOccurrences(of: "p2.txt", with: "p3.txt") } }

private func card(msg: String? = msg, kind: String? = "permission", screen: PromptScreen?, noOpenCall: Bool = true,
                  isReading: Bool = false, target: ApprovalTarget? = nil) -> PromptCard {
    PromptCard.make(statusKind: kind, msg: msg, target: target, isReading: isReading, screen: screen, noOpenCall: noOpenCall)
}

private func transcript(_ lines: [String]) -> Transcript {
    var t = Transcript()
    t.append(lines.flatMap { TranscriptParser.parse(line: $0, includeSidechain: false) })
    return t
}
private let openBash = #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"toolu_ls","name":"Bash","input":{"command":"ls"}}]}}"#
private let bashResult = #"{"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_ls","content":"ok"}]}}"#

// MARK: The card

@Test func aPermissionWithNoCallWrittenGetsAScreenBoundCard() throws {
    let screen = try parallel()
    guard case .permission(let prompt, let notes) = card(screen: screen) else {
        Issue.record("expected a permission card, got \(card(screen: screen))"); return
    }
    let unwritten = try #require(prompt.unwritten)
    #expect(unwritten.tool == "Write")
    #expect(unwritten.detail == "/Users/neel/Dev/herdie/.worktrees/_bench/plan5/e2e/p2.txt")
    #expect(prompt.tool == "Write")
    #expect(prompt.target == unwritten.detail)
    #expect(prompt.decisions == [.yes, .no])
    #expect(prompt.status == .ready)
    // The prompt block as the Mac shows it, the file's content included, up to the options.
    let shown = prompt.screenLines.map { $0.trimmingCharacters(in: .whitespaces) }
    #expect(shown.first == "Create file")
    #expect(shown.contains("p2.txt"))
    #expect(shown.contains("1 hi"))
    #expect(shown.last == "Do you want to create p2.txt?")
    #expect(!shown.contains { $0.contains("1. Yes") || $0.contains("Listing files") })
    #expect(notes == PermissionNotes(allow: true, deny: true))
}

@Test func anEmptyTranscriptHasNoOpenCall() {
    #expect(UnwrittenCall.noOpenCall(main: Transcript(), subagents: []))
    #expect(UnwrittenCall.noOpenCall(main: transcript([openBash, bashResult]), subagents: []))
}

@Test func anyOpenCallKeepsTodaysBehaviour() throws {
    let main = transcript([openBash])
    #expect(!UnwrittenCall.noOpenCall(main: main, subagents: []))
    // An unfinished subagent's open call counts too.
    let sub = SubagentState(id: "a1", meta: nil, modified: 990, phase: .running, transcript: main, transcriptReadAtSec: 1_000)
    #expect(!UnwrittenCall.noOpenCall(main: Transcript(), subagents: [sub]))
    var done = sub; done.phase = .done
    #expect(UnwrittenCall.noOpenCall(main: Transcript(), subagents: [done]))
    // With an open call the card is what it was: reading, then the fallback.
    let screen = try parallel()
    #expect(card(screen: screen, noOpenCall: false) == .fallback(lines: screen.lines, canCancel: true))
    #expect(card(screen: screen, noOpenCall: false, isReading: true) == .reading)
    // While the transcript may still catch up, it stays reading.
    #expect(card(screen: screen, isReading: true) == .reading)
}

@Test func aDetailNotOnScreenFallsBack() throws {
    let screen = PromptScreen.parse(try otherFile())
    #expect(card(screen: screen) == .fallback(lines: screen.lines, canCancel: true))
    // Nor does a bare suffix count: the path's tail must be a whole component.
    let tail = PromptScreen.parse(try edited { $0.replacingOccurrences(of: " p2.txt\n", with: " xp2.txt\n") })
    #expect(UnwrittenCall(statusKind: "permission", msg: msg)?.bound(to: tail).isShown(on: tail) == false)
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve Write: ") == nil)
}

@Test func rowOneNotYesFallsBack() throws {
    let screen = PromptScreen.parse(try rowOneNotYes())
    #expect(card(screen: screen) == .fallback(lines: screen.lines, canCancel: true))
    let moved = PromptScreen.parse(try cursorOnNo())
    #expect(card(screen: moved) == .fallback(lines: moved.lines, canCancel: true))
    let noNo = PromptScreen.parse(try edited { $0.replacingOccurrences(of: "   3. No\n", with: "   3. No, and tell Claude\n") })
    #expect(card(screen: noNo) == .fallback(lines: noNo.lines, canCancel: true))
    #expect(card(screen: nil) == .fallback(lines: [], canCancel: true))
}

@Test func onlyAPermissionMessageQualifies() throws {
    let screen = try parallel()
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve plan") == nil)
    #expect(UnwrittenCall(statusKind: "question", msg: msg) == nil)
    #expect(UnwrittenCall(statusKind: nil, msg: msg) == nil)
    #expect(UnwrittenCall(statusKind: "permission", msg: "answer: Which?") == nil)
    if case .permission = card(msg: "approve plan", screen: screen) { Issue.record("approve plan got a permission card") }
    if case .permission = card(kind: nil, screen: screen) { Issue.record("no hc kind got a permission card") }
}

@Test func aTruncatedDetailMatchesTheStartOfACommand() throws {
    let bash = PromptScreen.parse("""
    ────────────────────────────────────────
     Bash command

       python3 -c 'print(1)' && echo done
       Run a script

     Do you want to proceed?
     ❯ 1. Yes
       2. Yes, and don’t ask again for: python3 *
       3. No

     Esc to cancel · Tab to amend
    """)
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve Bash: python3 -c 'print(1)' && echo done")?.bound(to: bash).isShown(on: bash) == true)
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve Bash: python3 -c 'print(1)' &…")?.bound(to: bash).isShown(on: bash) == true)
    // Untruncated, a longer command on screen is another command.
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve Bash: python3 -c 'print(1)' &")?.bound(to: bash).isShown(on: bash) == false)
    #expect(UnwrittenCall(statusKind: "permission", msg: "approve Bash: echo done")?.bound(to: bash).isShown(on: bash) == false)
}

// MARK: Pressing keys

/// A fake Mac: `terminal.get` answers `stamp` (blocked, permission), `terminal.read` walks `screens` (the last repeats).
private final class Mac: @unchecked Sendable {
    private let lock = NSLock()
    private var screens: [String]
    private var stamp: PromptStamp
    var kind = "permission"
    init(screens: [String], stamp: PromptStamp = shownStamp) { self.screens = screens; self.stamp = stamp }
    func screen() -> String { lock.withLock { screens.count > 1 ? screens.removeFirst() : screens[0] } }
    func setStamp(_ s: PromptStamp) { lock.withLock { stamp = s } }
    func terminal() -> JSONValue {
        lock.withLock {
            .object(["address": .string("t1"), "status_ms": .int(Int64(stamp.statusMs ?? 0)),
                     "status": .object(["state": .string("blocked"), "app": .string("claude-code"),
                                        "kind": .string(kind), "msg": .string(stamp.msg ?? "")])])
        }
    }
}

private func actions(_ mac: Mac, _ log: CallLog, onInput: (@Sendable () -> Void)? = nil) async -> AgentActions {
    AgentActions(client: await recordingClient(log) { method, _ in
        switch method {
        case "terminal.get": return .ok(mac.terminal())
        case "terminal.read": return .ok(.object(["text": .string(mac.screen())]))
        case "terminal.keys", "terminal.send": onInput?(); return .ok(.object(["turn": .int(4)]))
        default: return .fail("unknown_method")
        }
    })
}

private func expectation() throws -> ApprovalExpectation {
    ApprovalExpectation(toolUseID: nil, prompt: shownStamp, unwritten: try shownCall())
}
/// The call as the card showed it: bound to the fixture's prompt block.
private func shownCall() throws -> UnwrittenCall { try #require(card(screen: try parallel()).unwritten) }
private let noPause: @Sendable (Duration) async throws -> Void = { _ in }
private func sentNothing(_ log: CallLog) -> Bool { !log.methods.contains("terminal.keys") && !log.methods.contains("terminal.send") }

@Test func allowPressesTheOneTimeYesFromTheScreen() async throws {
    let log = CallLog()
    try await actions(Mac(screens: [try parallelText()]), log)
        .approve(terminal: "t1", decision: .yes, expected: try expectation(), currentPending: { _ in .noneOpen })
    #expect(log.params("terminal.keys").map { $0["keys"] } == [.array([.string("1")])])
    #expect(Array(log.methods.suffix(2)) == ["terminal.get", "terminal.keys"])
}

@Test func denyPressesEscOnTheSameScreen() async throws {
    let log = CallLog()
    try await actions(Mac(screens: [try parallelText()]), log)
        .approve(terminal: "t1", decision: .no, expected: try expectation(), currentPending: { _ in .noneOpen })
    #expect(log.params("terminal.keys").map { $0["keys"] } == [.array([.string("esc")])])
    #expect(log.methods.contains("terminal.read"))
}

@Test func anOpenCallAppearingAbortsWithNothingSent() async throws {
    for live in [LiveCall.unknown, .named("toolu_write")] {
        let log = CallLog()
        await #expect(throws: ActionError.promptChanged) {
            try await actions(Mac(screens: [try parallelText()]), log)
                .approve(terminal: "t1", decision: .yes, expected: try expectation(), currentPending: { _ in live })
        }
        #expect(sentNothing(log))
    }
}

@Test func aChangedStampAbortsWithNothingSent() async throws {
    for changed in [PromptStamp(statusMs: msgMs + 1, msg: msg), PromptStamp(statusMs: msgMs, msg: "approve Write: /tmp/p2.txt")] {
        let log = CallLog()
        await #expect(throws: ActionError.promptChanged) {
            try await actions(Mac(screens: [try parallelText()], stamp: changed), log)
                .approve(terminal: "t1", decision: .yes, expected: try expectation(), currentPending: { _ in .noneOpen })
        }
        #expect(sentNothing(log))
    }
    // The stamp changes between the first get and the last one.
    let mac = Mac(screens: [try parallelText()])
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).approve(terminal: "t1", decision: .yes, expected: try expectation(), currentPending: { _ in
            mac.setStamp(PromptStamp(statusMs: msgMs + 1, msg: msg)); return .noneOpen
        })
    }
    #expect(sentNothing(log))
}

@Test func aChangedScreenAbortsWithNothingSent() async throws {
    for (screen, decision) in [(try otherFile(), ApprovalDecision.yes), (try rowOneNotYes(), .yes), (try cursorOnNo(), .yes),
                               (try otherFile(), .no), (try rowOneNotYes(), .no)] {
        let log = CallLog()
        await #expect(throws: (any Error).self) {
            try await actions(Mac(screens: [screen]), log)
                .approve(terminal: "t1", decision: decision, expected: try expectation(), currentPending: { _ in .noneOpen })
        }
        #expect(sentNothing(log))
    }
}

@Test func anExpectationForAnotherMessageSendsNothing() async throws {
    let log = CallLog()
    let other = ApprovalExpectation(toolUseID: nil, prompt: shownStamp,
                                    unwritten: try #require(UnwrittenCall(statusKind: "permission", msg: "approve Write: /a/p3.txt")).bound(to: try parallel()))
    await #expect(throws: ActionError.promptChanged) {
        try await actions(Mac(screens: [try parallelText()]), log)
            .approve(terminal: "t1", decision: .yes, expected: other, currentPending: { _ in .noneOpen })
    }
    // No stamp: nothing goes either.
    await #expect(throws: ActionError.promptChanged) {
        var unstamped = try expectation(); unstamped.prompt = nil
        try await actions(Mac(screens: [try parallelText()]), log)
            .approve(terminal: "t1", decision: .no, expected: unstamped, currentPending: { _ in .noneOpen })
    }
    #expect(sentNothing(log))
}

@Test func aQuestionKindSendsNothing() async throws {
    let mac = Mac(screens: [try parallelText()])
    mac.kind = "question"
    let log = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(mac, log).approve(terminal: "t1", decision: .no, expected: try expectation(), currentPending: { _ in .noneOpen })
    }
    #expect(sentNothing(log))
}

// MARK: Notes and cancel on the screen-bound card

private func noteRun(_ action: PromptAction) throws -> PromptRun {
    let screen = try parallel()
    let card = card(screen: screen)
    let steps = try #require(PromptSteps.make(action, card: card, screen: screen))
    return PromptRun(statusKind: card.statusKind, expected: try expectation(), steps: steps)
}

@Test func everyStepOfAScreenBoundCardChecksTheDetail() throws {
    let unwritten = try shownCall()
    for action in [PromptAction.allowWithNote("use p3"), .denyWithNote("not now"), .cancel] {
        let run = try noteRun(action)
        #expect(run.statusKind == "permission")
        for step in run.steps {
            guard case .all(let checks) = step.check else { Issue.record("\(action): unchecked step"); continue }
            #expect(checks.contains(.detail(unwritten)), "\(action)")
        }
    }
    #expect(try noteRun(.cancel).steps.map(\.input) == [.keys(["esc"])])
}

@Test func allowWithNoteRunsOnTheScreenBoundCard() async throws {
    let mac = Mac(screens: [try parallelText(), try Fixture.text("prompt-v339-parallel-write.txt")
        .replacingOccurrences(of: "❯ 1. Yes\n", with: "❯ 1. Yes, and tell Claude what to do next\n")])
    let log = CallLog()
    try await actions(mac, log).answer(terminal: "t1", run: try noteRun(.allowWithNote("use p3")),
                                       currentPending: { _ in .noneOpen }, pause: noPause)
    #expect(log.params("terminal.keys").map { $0["keys"] } == [.array([.string("tab")])])
    #expect(log.params("terminal.send").map { $0["text"] } == [.string("use p3")])
}

@Test func anOpenCallAppearingMidRunAborts() async throws {
    let mac = Mac(screens: [try parallelText(), try Fixture.text("prompt-v339-parallel-write.txt")
        .replacingOccurrences(of: "❯ 1. Yes\n", with: "❯ 1. Yes, and tell Claude what to do next\n")])
    let log = CallLog()
    let seen = Tally()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log).answer(terminal: "t1", run: try noteRun(.allowWithNote("use p3")), currentPending: { _ in
            return seen.next() == 0 ? .noneOpen : .unknown
        }, pause: noPause)
    }
    #expect(log.params("terminal.keys").count == 1)
    #expect(log.params("terminal.send").isEmpty)
}

@Test func aChangedStampOrScreenMidRunAborts() async throws {
    // A new prompt after the Tab.
    let mac = Mac(screens: [try parallelText()])
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac, log, onInput: { mac.setStamp(PromptStamp(statusMs: msgMs + 1, msg: msg)) })
            .answer(terminal: "t1", run: try noteRun(.allowWithNote("use p3")), currentPending: { _ in .noneOpen }, pause: noPause)
    }
    #expect(log.params("terminal.send").isEmpty)
    // Another file's prompt after the Tab.
    let mac2 = Mac(screens: [try parallelText(), try otherFile()
        .replacingOccurrences(of: "❯ 1. Yes\n", with: "❯ 1. Yes, and tell Claude what to do next\n")])
    let log2 = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(mac2, log2).answer(terminal: "t1", run: try noteRun(.allowWithNote("use p3")),
                                             currentPending: { _ in .noneOpen }, pause: noPause)
    }
    #expect(log2.params("terminal.send").isEmpty)
    // A changed screen before the first key: nothing at all.
    let log3 = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 0)) {
        try await actions(Mac(screens: [try otherFile()]), log3).answer(terminal: "t1", run: try noteRun(.cancel),
                                                                        currentPending: { _ in .noneOpen }, pause: noPause)
    }
    #expect(sentNothing(log3))
    // An open call before the first key: nothing at all.
    let log4 = CallLog()
    await #expect(throws: ActionError.promptChanged) {
        try await actions(Mac(screens: [try parallelText()]), log4).answer(terminal: "t1", run: try noteRun(.cancel),
                                                                           currentPending: { _ in .unknown }, pause: noPause)
    }
    #expect(sentNothing(log4))
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { defer { n += 1 }; return n } }
}

// MARK: Bound to the block the card showed (review I-1, I-2, M-1, M-2)

/// A Bash prompt whose block shows `command`.
private func bashScreen(_ command: String) -> String {
    """
    ────────────────────────────────────────
     Bash command

       \(command)
       List files

     Do you want to proceed?
     ❯ 1. Yes
       2. Yes, and don’t ask again for: ls *
       3. No

     Esc to cancel · Tab to amend
    """
}

@Test func theCardCarriesTheBlockItShowed() throws {
    let call = try shownCall()
    #expect(call.block.contains("Create file") && call.block.contains("1 hi"))
    #expect(call.block.last == "Do you want to create p2.txt?")
    // An unbound call (no block) is never shown.
    #expect(UnwrittenCall(statusKind: "permission", msg: msg)?.isShown(on: try parallel()) == false)
}

@Test func aDetailOnlyOutsideThePromptBlockFallsBack() throws {
    // Only the block's own `p2.txt` line changes: `Write(p2.txt)` above the rule and the question still say p2.txt.
    let text = try edited { $0.replacingOccurrences(of: "\n p2.txt\n", with: "\n p9.txt\n") }
    #expect(text.contains("Write(p2.txt)") && text.contains("Do you want to create p2.txt?"))
    let screen = PromptScreen.parse(text)
    #expect(card(screen: screen) == .fallback(lines: screen.lines, canCancel: true))
}

@Test func anotherCommandsBlockUnderTheOldStampSendsNothing() async throws {
    // The card showed `ls`; hc still says `approve Bash: ls` with the old status_ms, but the Mac shows another block.
    let bashMsg = "approve Bash: ls"
    let bashStamp = PromptStamp(statusMs: msgMs, msg: bashMsg)
    let shown = try #require(card(msg: bashMsg, screen: PromptScreen.parse(bashScreen("ls"))).unwritten)
    let other = PromptScreen.parse(bashScreen("ls && rm -rf build"))
    #expect(!shown.isShown(on: other))
    for decision in [ApprovalDecision.yes, .no] {
        let log = CallLog()
        await #expect(throws: ActionError.promptChanged) {
            try await actions(Mac(screens: [bashScreen("ls && rm -rf build")], stamp: bashStamp), log)
                .approve(terminal: "t1", decision: decision,
                         expected: ApprovalExpectation(toolUseID: nil, prompt: bashStamp, unwritten: shown),
                         currentPending: { _ in .noneOpen })
        }
        #expect(sentNothing(log))
    }
    // A truncated msg is a prefix: the block binding still refuses the longer command.
    let cutMsg = "approve Bash: ls &…"
    let cut = try #require(card(msg: cutMsg, screen: PromptScreen.parse(bashScreen("ls && pwd"))).unwritten)
    #expect(!cut.isShown(on: other))
    #expect(cut.isShown(on: PromptScreen.parse(bashScreen("ls  &&   pwd"))))     // whitespace only: the same block
}

@Test func aBlockThatChangedBetweenCardAndTapSendsNothing() async throws {
    let changed = try edited { $0.replacingOccurrences(of: "  1 hi\n", with: "  1 bye\n") }
    #expect(card(screen: PromptScreen.parse(changed)).unwritten != nil)    // a card of its own, but not the one shown
    for decision in [ApprovalDecision.yes, .no] {
        let log = CallLog()
        await #expect(throws: ActionError.promptChanged) {
            try await actions(Mac(screens: [changed]), log)
                .approve(terminal: "t1", decision: decision, expected: try expectation(), currentPending: { _ in .noneOpen })
        }
        #expect(sentNothing(log))
    }
    // Note runs: every step's `.detail` check is the shown block.
    let log = CallLog()
    await #expect(throws: PromptDriveError.mismatch(sent: 0)) {
        try await actions(Mac(screens: [changed]), log).answer(terminal: "t1", run: try noteRun(.denyWithNote("no")),
                                                               currentPending: { _ in .noneOpen }, pause: noPause)
    }
    #expect(sentNothing(log))
    // And mid-run: the block changes after the Tab.
    let log2 = CallLog()
    let afterTab = changed.replacingOccurrences(of: "❯ 1. Yes\n", with: "❯ 1. Yes, and tell Claude what to do next\n")
    await #expect(throws: PromptDriveError.mismatch(sent: 1)) {
        try await actions(Mac(screens: [try parallelText(), afterTab]), log2)
            .answer(terminal: "t1", run: try noteRun(.allowWithNote("x")), currentPending: { _ in .noneOpen }, pause: noPause)
    }
    #expect(log2.params("terminal.send").isEmpty)
}

@Test func aOneLetterPathTailNeedsTheShownBlock() throws {
    let oneLetter = { (name: String) in PromptScreen.parse("""
    ────────────────────────────────────────
     Create file
     \(name)

     Do you want to create \(name)?
     ❯ 1. Yes
       2. Yes, and switch to accept edits
       3. No

     Tab to amend · Esc to cancel
    """) }
    let shown = try #require(card(msg: "approve Write: /r/a", screen: oneLetter("a")).unwritten)
    #expect(shown.isShown(on: oneLetter("a")))
    // Another prompt whose block also has a line `a` (here: content) is still another block.
    let other = PromptScreen.parse("""
    ────────────────────────────────────────
     Create file
     b
     a

     Do you want to create b?
     ❯ 1. Yes
       3. No
    """)
    #expect(!shown.isShown(on: other))
}
