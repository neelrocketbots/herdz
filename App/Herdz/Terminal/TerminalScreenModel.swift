import Foundation
import Observation
import HerdzCore

/// The Terminal screen: polls the screen while visible, sends commands and keys.
@MainActor @Observable
final class TerminalScreenModel {
    let terminalID: String
    private(set) var lines: [String] = []
    /// Shown for `errorLifetime`, then cleared; a newer error restarts the clock.
    private(set) var error: String?
    private(set) var isSending = false
    var draft = ""

    @ObservationIgnored private let store: HerdrStore
    @ObservationIgnored private let deps: TerminalDeps
    @ObservationIgnored private let errorLifetime: Duration
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var errorGeneration = 0
    /// The last read failure shown: the same failure on a repeated read is not announced again.
    @ObservationIgnored private var lastReadError: String?

    init(terminalID: String, store: HerdrStore, deps: TerminalDeps, errorLifetime: Duration = .seconds(3)) {
        self.terminalID = terminalID
        self.store = store
        self.deps = deps
        self.errorLifetime = errorLifetime
    }

    var terminal: Terminal? { store.terminal(terminalID) }
    /// A Claude terminal on a prompt: the screen offers Review (the chat with its approve sheet open).
    var needsApproval: Bool {
        guard let terminal, terminal.isClaudeAgent else { return false }
        return terminal.status?.phase == .blocked
    }
    var canSend: Bool { !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A newer refresh, or cancellation, makes this one's result moot: it is dropped, error included.
    /// Returns whether the read worked.
    @discardableResult
    func refresh() async -> Bool {
        refreshGeneration += 1
        let generation = refreshGeneration
        // What the store showed before the read: the screen that comes back shows at least that.
        let before = LiveStatus(stored: terminal)
        do {
            let text = try await deps.screen(terminalID, TerminalCalls.screenHistory)
            guard generation == refreshGeneration, !Task.isCancelled else { return true }
            lastReadError = nil
            shownStatus = before
            let new = ScreenText.lines(text)
            if new != lines { lines = new; unchanged = 0 } else { unchanged += 1 }
            return true
        } catch is CancellationError {
            return true
        } catch {
            guard generation == refreshGeneration, !Task.isCancelled else { return true }
            let message = Self.message(error, fallback: "Couldn't read this terminal.")
            if message != lastReadError { lastReadError = message; show(message) }
            return false
        }
    }

    private func show(_ message: String) {
        error = message
        errorGeneration += 1
        let generation = errorGeneration
        let lifetime = errorLifetime
        Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard let self, generation == self.errorGeneration else { return }
            self.error = nil
        }
    }

    /// Good reads in a row that showed the same screen; `run` reads less often while it grows (`PollPace`).
    @ObservationIgnored private var unchanged = 0
    /// Set after a send or key press: the next tick reads too, and the pace starts over (output may follow).
    @ObservationIgnored private var nudged = false

    private func nudge() { nudged = true; unchanged = 0 }

    /// While on screen: read now, then on ticks every `interval`. An unchanged screen is read every 2nd, then 4th
    /// tick, and `saving` doubles that; failures back off as before (see `PollPace`). A status change in the store,
    /// or a send or key press, reads on the next tick. A terminal that is not live is read once.
    func run(every interval: Duration = .seconds(1), saving: @escaping () -> Bool = { DataSaver.isOn }) async {
        var failures = 0
        var wait = 0
        var seen = LiveStatus(stored: terminal)
        while !Task.isCancelled {
            let status = LiveStatus(stored: terminal)
            if wait <= 0 || nudged || status != seen {
                seen = status
                nudged = false
                failures = await refresh() ? 0 : failures + 1
                if let terminal, !terminal.isLive { break }
                wait = PollPace.ticks(unchanged: unchanged, failures: failures, saving: saving())
            }
            wait -= 1
            do { try await Task.sleep(for: interval) } catch { break }
        }
    }

    /// Types the command and presses Enter. On failure, or refused, the command stays in the field.
    /// An agent's terminal first checks a fresh `terminal.get` (`LiveStatus.allowsLineOnScreen`): never into a
    /// prompt (the line's first character could pick an option, Enter approves; prompts go through Review or the
    /// key bar), and not while it works (hc presses after ~3 s of quiet, and a prompt may open meanwhile).
    /// A shell has no agent status and is not held up. A failed read sends nothing.
    func send() async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .newlines)
        isSending = true
        defer { isSending = false }
        do {
            let now = try await deps.status(terminalID)
            guard now.allowsLineOnScreen else {
                show(now.isBlocked ? "Not sent. Answer the prompt first." : "Claude is working.")
                if now.isBlocked { await refresh() }
                return
            }
        } catch {
            if !(error is CancellationError) { show(Self.message(error, fallback: "Couldn't check this terminal.")) }
            return
        }
        // Anything typed during the check stays; the command checked is what goes.
        if draft.trimmingCharacters(in: .newlines) == text { draft = "" }
        do {
            try await deps.send(terminalID, text)
            await refresh()
            nudge()
        } catch {
            // Don't overwrite anything typed meanwhile.
            if draft.isEmpty { draft = text }
            if !(error is CancellationError) { show(Self.message(error, fallback: "Couldn't send.")) }
        }
    }

    /// True while a key press runs; the bar and typed keys wait for it.
    private(set) var isPressing = false
    /// A key may go now: no other press or send is running. Otherwise it would be dropped, so what is armed stays.
    var canPress: Bool { !isPressing && !isSending }

    /// ctrl and alt from the key bar: they apply to the next key or typed character.
    var modifiers = ModifierLatch()

    func tap(_ item: KeyBarItem) async {
        if case .key = item, !canPress { return }
        guard let combo = modifiers.tap(item) else { return }
        await press(combo)
    }

    func press(_ key: TerminalKey) async { await press(KeyCombo(key)) }

    /// The store's status when the screen on display was read: a prompt is on it only if it was open by then.
    @ObservationIgnored private var shownStatus: LiveStatus?

    /// `claimed`: `interceptTyped` already took the pressing slot for this combo, so it can't be dropped.
    /// The raw screen is the escape hatch, so keys mostly go as typed. Enter, digits and arrows first check a fresh
    /// `terminal.get` (`LiveStatus.allowsOnScreen`): not while the agent works (hc presses after ~3 s of quiet and
    /// a prompt opening meanwhile would take them), and on a prompt only once the screen on display shows it.
    func press(_ combo: KeyCombo, claimed: Bool = false) async {
        guard claimed || canPress else { return }
        isPressing = true
        defer { isPressing = false }
        do {
            var wasBlocked = false
            if combo.answersPrompt {
                let now = try await deps.status(terminalID)
                guard now.allowsOnScreen(combo, seen: shownStatus) else {
                    show(now.isBlocked ? "A prompt just opened." : "Claude is working.")
                    if now.isBlocked { await refresh() }
                    return
                }
                wasBlocked = now.isBlocked
            }
            let outcome = try await deps.keys(terminalID, [combo.hcName])
            // Went to a prompt that opened after the check (or one never checked for): say so.
            if outcome.isBlocked, !wasBlocked { show("Claude needs your approval.") }
            await refresh()
            nudge()
        } catch is CancellationError {
        } catch {
            show(Self.message(error, fallback: "Couldn't press that key."))
        }
    }

    /// With ctrl or alt armed, one character typed at the end of the command is a key, not text.
    /// Not while a key can't go: the character stays typed and the modifier stays armed.
    func interceptTyped(from old: String, to new: String) -> KeyCombo? {
        guard canPress, let hit = modifiers.intercept(old: old, new: new) else { return nil }
        draft = hit.draft
        isPressing = true                                      // claimed: the caller presses with `claimed: true`
        return hit.combo
    }

    static let waitingForApproval = "Claude is waiting for approval."

    /// hc failures in terminal words; anything else gets `fallback`.
    static func message(_ error: Error, fallback: String) -> String {
        if let missing = error as? NewSpaceError { return missing.message }
        return (error as? ActionError)?.terminalMessage ?? fallback
    }
}
