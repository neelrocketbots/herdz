import Foundation
import Observation
import HerdieCore

/// A pane card's live preview: the last lines of its screen.
@MainActor @Observable
final class PanePreviewModel {
    let terminalID: String
    private(set) var lines: [String] = []
    @ObservationIgnored private let screen: @Sendable (String, Int) async throws -> String

    init(terminalID: String, screen: @escaping @Sendable (String, Int) async throws -> String) {
        self.terminalID = terminalID
        self.screen = screen
    }

    /// Screen only (no history). A failed read keeps the last preview, so a hiccup doesn't blank the card.
    func refresh() async {
        guard let text = try? await screen(terminalID, 0) else { return }
        lines = ScreenText.preview(text)
    }

    /// While the card is visible: read now, then every `interval`. The card restarts this when the
    /// terminal's turn or status changes, so those show at once.
    func run(every interval: Duration = .seconds(2)) async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: interval) } catch { break }
        }
    }
}
