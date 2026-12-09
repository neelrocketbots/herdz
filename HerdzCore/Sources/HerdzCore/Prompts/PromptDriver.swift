import Foundation

/// One card answer: the steps, the prompt they are for, and the `kind` hc must report.
public struct PromptRun: Equatable, Sendable {
    /// `permission` or `question`; nil: don't check (an older hc without `kind`, or the fallback's Esc).
    public var statusKind: String?
    public var expected: ApprovalExpectation
    public var steps: [PromptStep]
    /// A plan answer: the plan file must read as the text the card showed before each key (`PromptCard.planBinding`).
    public var plan: PlanBinding?
    public init(statusKind: String?, expected: ApprovalExpectation, steps: [PromptStep], plan: PlanBinding? = nil) {
        self.statusKind = statusKind; self.expected = expected; self.steps = steps; self.plan = plan
    }
    /// Just Esc: allowed without a named call, like `approve`'s No.
    public var isEscapeOnly: Bool { steps == PromptSteps.escape }

    /// The questions this run answers: each question's steps check its question text; the review step doesn't.
    var questionIndices: Set<Int> {
        Set(steps.filter { Self.asksQuestion($0.check) }.map(\.answer))
    }

    /// Questions whose every step went in the first `sent` steps.
    func answered(sent: Int) -> Int {
        let pending = Set(steps.dropFirst(sent).map(\.answer))
        return questionIndices.subtracting(pending).count
    }

    private static func asksQuestion(_ check: ScreenCheck) -> Bool {
        switch check {
        case .question: return true
        case .all(let checks): return checks.contains { if case .question = $0 { true } else { false } }
        default: return false
        }
    }
}

public enum PromptDriveError: Error, Equatable, Sendable {
    /// The screen didn't show what step `sent` needs (or the prompt moved on mid-run). `sent` steps already went:
    /// 0 means nothing was typed.
    /// A key whose call failed (or was cancelled) counts as sent: it may have landed.
    case mismatch(sent: Int)
    /// Before any key, the plan file no longer read as the plan shown: `current` is what it reads now (nil: it
    /// couldn't be read). Nothing was sent.
    case planChanged(current: String?)

    /// One line on how far `run` got before it stopped.
    public func message(for run: PromptRun) -> String {
        switch self {
        case .planChanged(let current):
            return current == nil ? "Can't read the plan. Open Terminal." : "The plan changed. Check it again."
        case .mismatch(let sent):
            if sent == 0 { return "Nothing was sent." }
            let total = run.questionIndices.count
            if total == 0 { return "Stopped partway." }
            let answered = run.answered(sent: sent)
            // Only the review's Submit is left.
            if answered == total, sent < run.steps.count { return "Answers entered, not submitted." }
            return "Stopped after answering \(run.answered(sent: sent)) of \(total)."
        }
    }
}

public enum PromptDriver {
    /// Each step's screen is read this often, at most `checks` times, until it shows the step's marker (Task 0).
    public static let poll: Duration = .milliseconds(250)
    public static let checks = 24
}

extension AgentActions {
    /// Answers a prompt card, step by step, only while it is the prompt the user saw.
    ///
    /// 0. A run with no shown prompt (`run.expected.prompt == nil`) sends nothing; neither does one without a named
    ///    call, unless it is just Esc or bound to a call-less prompt (`run.expected.unwritten`, whose msg must be the
    ///    shown prompt's, with `kind` `permission`).
    /// 1. `terminal.get`: blocked, `kind` as `run.statusKind` (when both are known; hc must send it for an unwritten
    ///    call), and the same `status_ms` and msg as `run.expected.prompt`. Then `currentPending(live)` must still name
    ///    `run.expected.toolUseID`.
    /// 2. For each step: read the screen until it satisfies the step's check (`PromptDriver`; `.noRead` skips this),
    ///    for an unwritten call `currentPending` again, which must still find no open call (`.noneOpen`),
    ///    for a plan answer (`run.plan`) the plan file, which must read as the plan shown (`.planChanged` before the
    ///    first key), `terminal.get` again with the checks of 1, then press (keys, or a force-send for text). The
    ///    same `status_ms` means the same prompt, so the same call.
    ///
    /// Before the first key, failures throw as `approve` does (`.promptChanged`, or `.mismatch(sent: 0)` for the
    /// screen). A key whose call fails or is cancelled counts as sent. After a key, any failure, cancellation
    /// included, throws `.mismatch(sent:)`: the prompt is half answered
    /// and the user must finish in the terminal. A race remains, as for `approve`: hc has no atomic guard between
    /// get and keys.
    public func answer(terminal: String, run: PromptRun,
                       currentPending: @Sendable (PromptStamp) async throws -> LiveCall,
                       pause: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async throws {
        guard let stamp = run.expected.prompt else { throw ActionError.promptChanged }
        guard !run.steps.isEmpty else { return }
        let unwritten = run.expected.unwritten != nil
        if let call = run.expected.unwritten {
            // Every step is bound to the screen (`PromptSteps.bound`): none goes unread.
            guard run.expected.toolUseID == nil, run.statusKind == "permission",
                  !call.block.isEmpty, call.isFor(msg: stamp.msg),
                  run.steps.allSatisfy({ step in
                      if case .all(let checks) = step.check { checks.contains(.detail(call)) } else { false }
                  }) else { throw ActionError.promptChanged }
        } else if run.expected.toolUseID == nil, !run.isEscapeOnly { throw ActionError.promptChanged }
        let live = try await blockedPrompt(terminal: terminal, kind: run.statusKind, stamp: stamp, kindRequired: unwritten)
        if let id = run.expected.toolUseID {
            let pending: LiveCall
            do { pending = try await currentPending(live) } catch { throw ActionError.from(error) }
            guard pending == .named(id) else { throw ActionError.promptChanged }
        }
        for (sent, step) in run.steps.enumerated() {
            do {
                if step.check != .noRead {
                    try await waitForScreen(terminal, step.check, pause: pause) {
                        _ = try await blockedPrompt(terminal: terminal, kind: run.statusKind, stamp: stamp, kindRequired: unwritten)
                    }
                }
                if unwritten { try await requireNoneOpen(live, currentPending) }
                if let plan = run.plan { try await requirePlan(plan) }
                _ = try await blockedPrompt(terminal: terminal, kind: run.statusKind, stamp: stamp, kindRequired: unwritten)
            } catch {
                if sent > 0 { throw PromptDriveError.mismatch(sent: sent) }
                throw error
            }
            // A failed or cancelled call may still have pressed the key.
            do { try await press(terminal, step.input) } catch { throw PromptDriveError.mismatch(sent: sent + 1) }
        }
    }

    /// Reads the screen until it satisfies `check`. After each read that doesn't, `stillShown` re-checks the prompt
    /// (`terminal.get`): one answered on the Mac, or replaced, stops the wait at once instead of after every check.
    private func waitForScreen(_ terminal: String, _ check: ScreenCheck,
                               pause: @Sendable (Duration) async throws -> Void,
                               stillShown: () async throws -> Void) async throws {
        for attempt in 0..<PromptDriver.checks {
            if attempt > 0 { try await pause(PromptDriver.poll) }
            let text: String
            do { text = try await TerminalFooter.read(terminal: terminal, client: client) } catch { throw ActionError.from(error) }
            if PromptScreen.parse(text).satisfies(check) { return }
            try await stillShown()
        }
        throw PromptDriveError.mismatch(sent: 0)
    }

    /// The plan file still reads as the plan shown.
    private func requirePlan(_ plan: PlanBinding) async throws {
        let file: FileReadResult
        do {
            file = try await client.call("file.read", ["path": .string(plan.path)], as: FileReadResult.self)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PromptDriveError.planChanged(current: nil)
        }
        guard plan.matches(file.text) else { throw PromptDriveError.planChanged(current: file.text) }
    }

    private func press(_ terminal: String, _ input: PromptInput) async throws {
        do {
            switch input {
            case .keys(let names):
                _ = try await client.call("terminal.keys", ["terminal": .string(terminal), "keys": .array(names.map(JSONValue.string))])
            case .text(let text):
                _ = try await client.call("terminal.send", ["terminal": .string(terminal), "text": .string(text), "force": .bool(true)])
            }
        } catch { throw ActionError.from(error) }
    }
}
