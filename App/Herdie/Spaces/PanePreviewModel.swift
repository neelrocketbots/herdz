import Foundation
import Observation
import HerdieCore

/// A pane card's live preview: the last lines of its screen.
@MainActor @Observable
final class PanePreviewModel {
    let terminalID: String
    private(set) var lines: [String] = []
    /// A Claude pane: the card shows its conversation or dialog, not its input box and footer.
    @ObservationIgnored var isAgent = false
    @ObservationIgnored private let screen: @Sendable (String, Int) async throws -> String

    init(terminalID: String, screen: @escaping @Sendable (String, Int) async throws -> String) {
        self.terminalID = terminalID
        self.screen = screen
    }

    /// Screen only (no history). A failed read keeps the last preview, so a hiccup doesn't blank the card.
    /// Returns whether the read worked.
    @discardableResult
    func refresh() async -> Bool {
        guard let text = try? await screen(terminalID, 0) else { return false }
        lines = isAgent ? ScreenText.agentPreview(text) : ScreenText.preview(text)
        return true
    }

    /// The wait before the next read: `base`, doubling per consecutive failure, at most 5x base (2 s, 4 s, 8 s, 10 s).
    nonisolated static func delay(base: Duration, failures: Int) -> Duration {
        min(base * (1 << min(max(failures, 0), 3)), base * 5)
    }

    /// Whether a card keeps reading its screen: only a live pane that is working, or has no agent status (a
    /// plain shell). Idle, done and blocked agents change only with their turn or state, which restarts the card.
    nonisolated static func polls(_ terminal: Terminal) -> Bool {
        guard terminal.isLive else { return false }
        guard let status = terminal.status else { return true }
        return status.phase == .working
    }

    /// While the card is visible: read now, then every `interval`. The card restarts this when the
    /// terminal's turn or status changes, so those show at once.
    func run(every interval: Duration = .seconds(2)) async {
        var failures = 0
        while !Task.isCancelled {
            failures = await refresh() ? 0 : failures + 1
            do { try await Task.sleep(for: Self.delay(base: interval, failures: failures)) } catch { break }
        }
    }
}
