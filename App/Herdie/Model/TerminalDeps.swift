import Foundation
import HerdieCore

/// Everything the Space and Terminal screens do to terminals and the layout. Views call these, never hc.
struct TerminalDeps: Sendable {
    var screen: @Sendable (_ terminal: String, _ history: Int) async throws -> String
    var send: @Sendable (_ terminal: String, _ text: String) async throws -> Void
    /// Returns what hc saw when it pressed (blocked: the keys went to a prompt).
    var keys: @Sendable (_ terminal: String, _ keys: [String]) async throws -> KeysOutcome
    /// The live status (`terminal.get`): Enter, digits and arrows check it first.
    var status: @Sendable (_ terminal: String) async throws -> LiveStatus = { _ in LiveStatus(state: nil, statusMs: nil) }
    var interrupt: @Sendable (_ terminal: String) async throws -> String
    var close: @Sendable (_ terminal: String) async throws -> Void
    var restart: @Sendable (_ terminal: Terminal) async throws -> Void
    var newTerminal: @Sendable (_ request: NewTerminal) async throws -> Void
    /// Returns the new tab's id.
    var newTab: @Sendable (_ spaceID: String, _ folder: String) async throws -> String
    /// Returns the new space's id. Throws `NewSpaceError.noFolder` when the Mac has no such folder.
    var newSpace: @Sendable (_ folder: String) async throws -> String
}

extension TerminalDeps {
    /// Reads empty screens and does nothing: previews and tests start from this and replace what they need.
    static let noop = TerminalDeps(
        screen: { _, _ in "" },
        send: { _, _ in },
        keys: { _, _ in KeysOutcome() },
        interrupt: { _ in "stopped" },
        close: { _ in },
        restart: { _ in },
        newTerminal: { _ in },
        newTab: { _, _ in "" },
        newSpace: { _ in "" }
    )
}

extension RestartError {
    /// The new terminal is running; the words name it so the user can find it.
    var surfaced: ActionError {
        switch self {
        case .partial(let newAddress, let underlying): .other("Started \(newAddress), but: \(underlying.terminalMessage)")
        }
    }
}
