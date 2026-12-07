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

    init(terminalID: String, store: HerdrStore, deps: TerminalDeps, errorLifetime: Duration = .seconds(3)) {
        self.terminalID = terminalID
        self.store = store
        self.deps = deps
        self.errorLifetime = errorLifetime
    }

    var terminal: Terminal? { store.terminal(terminalID) }
    var canSend: Bool { !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// A newer refresh, or cancellation, makes this one's result moot: it is dropped, error included.
    func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        do {
            let text = try await deps.screen(terminalID, TerminalCalls.screenHistory)
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            let new = ScreenText.lines(text)
            if new != lines { lines = new }
        } catch is CancellationError {
        } catch {
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            show(Self.message(error, fallback: "Couldn't read this terminal."))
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

    /// While on screen: read now, then every `interval`.
    func run(every interval: Duration = .seconds(1)) async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: interval) } catch { break }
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

    func press(_ key: TerminalKey) async {
        do {
            try await deps.keys(terminalID, [key])
            await refresh()
        } catch is CancellationError {
        } catch {
            show(Self.message(error, fallback: "Couldn't press that key."))
        }
    }

    /// hc failures in terminal words; anything else gets `fallback`.
    static func message(_ error: Error, fallback: String) -> String {
        if let missing = error as? NewSpaceError { return missing.message }
        return (error as? ActionError)?.terminalMessage ?? fallback
    }
}
