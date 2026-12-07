import Foundation
import Observation
import HerdieCore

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
    var canSend: Bool { !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A newer refresh, or cancellation, makes this one's result moot: it is dropped, error included.
    /// Returns whether the read worked.
    @discardableResult
    func refresh() async -> Bool {
        refreshGeneration += 1
        let generation = refreshGeneration
        do {
            let text = try await deps.screen(terminalID, TerminalCalls.screenHistory)
            guard generation == refreshGeneration, !Task.isCancelled else { return true }
            lastReadError = nil
            let new = ScreenText.lines(text)
            if new != lines { lines = new }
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

    /// While on screen: read now, then every `interval`, backing off while reads fail (see
    /// `PanePreviewModel.delay`). A terminal that is not live is read once.
    func run(every interval: Duration = .seconds(1)) async {
        var failures = 0
        while !Task.isCancelled {
            failures = await refresh() ? 0 : failures + 1
            if let terminal, !terminal.isLive { break }
            do { try await Task.sleep(for: PanePreviewModel.delay(base: interval, failures: failures)) } catch { break }
        }
    }

    /// Types the command and presses Enter. On failure the command stays in the field.
    func send() async {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .newlines)
        isSending = true
        draft = ""
        defer { isSending = false }
        do {
            try await deps.send(terminalID, text)
            await refresh()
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

    /// `claimed`: `interceptTyped` already took the pressing slot for this combo, so it can't be dropped.
    func press(_ combo: KeyCombo, claimed: Bool = false) async {
        guard claimed || canPress else { return }
        isPressing = true
        defer { isPressing = false }
        do {
            try await deps.keys(terminalID, [combo.hcName])
            await refresh()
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

    /// hc failures in terminal words; anything else gets `fallback`.
    static func message(_ error: Error, fallback: String) -> String {
        if let missing = error as? NewSpaceError { return missing.message }
        return (error as? ActionError)?.terminalMessage ?? fallback
    }
}
