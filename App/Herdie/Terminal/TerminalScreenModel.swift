import Foundation
import Observation
import HerdieCore

/// The Terminal screen: polls the screen while visible, sends commands and keys.
@MainActor @Observable
final class TerminalScreenModel {
    let terminalID: String
    private(set) var lines: [String] = []
    private(set) var error: String?
    private(set) var isSending = false
    var draft = ""

    @ObservationIgnored private let store: HerdrStore
    @ObservationIgnored private let deps: TerminalDeps

    init(terminalID: String, store: HerdrStore, deps: TerminalDeps) {
        self.terminalID = terminalID
        self.store = store
        self.deps = deps
    }

    var terminal: Terminal? { store.terminal(terminalID) }
    var canSend: Bool { !isSending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func refresh() async {
        do {
            let text = try await deps.screen(terminalID, TerminalCalls.screenHistory)
            lines = ScreenText.lines(text)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = Self.message(error, fallback: "Couldn't read this terminal.")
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
            error = nil
            await refresh()
        } catch {
            draft = text
            if !(error is CancellationError) { self.error = Self.message(error, fallback: "Couldn't send.") }
        }
    }

    func press(_ key: TerminalKey) async {
        do {
            try await deps.keys(terminalID, [key])
            error = nil
            await refresh()
        } catch is CancellationError {
        } catch {
            self.error = Self.message(error, fallback: "Couldn't press that key.")
        }
    }

    /// hc failures in terminal words; anything else gets `fallback`.
    static func message(_ error: Error, fallback: String) -> String {
        (error as? ActionError)?.terminalMessage ?? fallback
    }
}
