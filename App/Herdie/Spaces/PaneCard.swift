import SwiftUI
import HerdieCore

/// One pane on the Space screen: title, live preview, and a … menu. A Claude card opens the chat;
/// any other card opens the Terminal screen.
struct PaneCard: View {
    let terminal: Terminal
    let onStop: () -> Void
    let onClose: () -> Void
    /// Nil hides Restart (Task 0 found the phone can't place a terminal into a tab).
    let onRestart: (() -> Void)?
    @State private var preview: PanePreviewModel

    init(
        terminal: Terminal,
        screen: @escaping @Sendable (String, Int) async throws -> String,
        onStop: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onRestart: (() -> Void)? = nil
    ) {
        self.terminal = terminal
        self.onStop = onStop
        self.onClose = onClose
        self.onRestart = onRestart
        _preview = State(initialValue: PanePreviewModel(terminalID: terminal.address, screen: screen))
    }

    var body: some View {
        NavigationLink(value: terminal.isClaudeAgent ? Route.chat(terminal.address) : Route.terminal(terminal.address)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if terminal.status?.phase == .working { ProgressView().controlSize(.small) }
                    Text(terminal.paneTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let state = stateText {
                        Text(state).font(.caption).foregroundStyle(terminal.status?.phase == .blocked ? .orange : .secondary)
                    }
                    Spacer(minLength: 40)   // room for the … menu
                }
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) { menu.padding(6) }
        // Restarts the preview loop (an immediate read) when the turn or status changes.
        .task(id: RefreshKey(turn: terminal.turn, state: terminal.status?.state)) { await preview.run() }
    }

    private struct RefreshKey: Equatable {
        let turn: UInt64
        let state: String?
    }

    private var stateText: String? {
        if !terminal.isLive { return "Exited" }
        switch terminal.status?.phase {
        case .blocked: return "Needs you"
        case .working: return "Working"
        case .done: return "Done"
        default: return nil
        }
    }

    private var menu: some View {
        Menu {
            Button("Stop", systemImage: "stop.circle", action: onStop)
            if let onRestart { Button("Restart…", systemImage: "arrow.clockwise", action: onRestart) }
            Button("Close…", systemImage: "xmark.circle", role: .destructive, action: onClose)
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(terminal.paneTitle)")
    }
}
