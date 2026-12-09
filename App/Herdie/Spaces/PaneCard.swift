import SwiftUI
import HerdieCore

/// One pane on the Space screen: title, live preview, and a … menu. A Claude card opens the chat;
/// any other card opens the Terminal screen.
struct PaneCard: View {
    @Environment(Preferences.self) private var prefs
    let terminal: Terminal
    let onStop: () -> Void
    let onClose: () -> Void
    /// Nil hides Restart (Task 0 found the phone can't place a terminal into a tab).
    let onRestart: (() -> Void)?
    /// Claude panes: open the raw terminal instead of the chat.
    let onOpenTerminal: (() -> Void)?
    /// An action on this pane is running: its menu is off and a spinner shows.
    let busy: Bool
    /// This card's own message (an action failed or did nothing).
    let notice: String?
    /// For the VoiceOver label.
    let spaceName: String?
    @State private var preview: PanePreviewModel
    /// The … button's size: grows with Dynamic Type, never below a 44 pt hit target.
    @ScaledMetric(relativeTo: .body) private var menuSize: CGFloat = 44
    @Environment(\.dynamicTypeSize) private var typeSize

    init(
        terminal: Terminal,
        screen: @escaping @Sendable (String, Int) async throws -> String,
        onStop: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onRestart: (() -> Void)? = nil,
        onOpenTerminal: (() -> Void)? = nil,
        busy: Bool = false,
        notice: String? = nil,
        spaceName: String? = nil
    ) {
        self.busy = busy
        self.notice = notice
        self.spaceName = spaceName
        self.terminal = terminal
        self.onStop = onStop
        self.onClose = onClose
        self.onRestart = onRestart
        self.onOpenTerminal = onOpenTerminal
        _preview = State(initialValue: PanePreviewModel(terminalID: terminal.address, screen: screen))
    }

    var body: some View {
        NavigationLink(value: Route.pane(terminal)) {
            VStack(alignment: .leading, spacing: 8) {
                // At accessibility sizes the title wraps and the state goes under it.
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(terminal.paneTitle).font(.subheadline.weight(.semibold)).lineLimit(3)
                            .padding(.trailing, max(menuSize, 44) - 4)
                        HStack(spacing: 8) { stateIcon; busyMark }
                    }
                } else {
                    HStack(spacing: 8) {
                        Text(terminal.paneTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        stateIcon
                        busyMark
                        Spacer(minLength: max(menuSize, 44) - 4)   // room for the … menu
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).terminalFont(sizeOffset: -1).foregroundStyle(prefs.terminalTheme.foregroundColor).lineLimit(1)
                    }
                }
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
                .padding(8)
                .background(prefs.terminalTheme.backgroundColor, in: .rect(cornerRadius: 10))
                if let notice { Text(notice).font(.footnote).foregroundStyle(.orange) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .overlay(alignment: .topTrailing) { menu.padding(2) }
        // Polling runs only while the card is on screen: the LazyVStack builds visible cards and `.task` is
        // cancelled when one scrolls away. That is the bound on concurrent reads. It restarts (an immediate
        // read) when the turn or status changes. A terminal that is not live is read once, not polled.
        .task(id: RefreshKey(turn: terminal.turn, state: terminal.status?.state, live: terminal.isLive, agent: terminal.isClaudeAgent)) {
            preview.isAgent = terminal.isClaudeAgent
            if PanePreviewModel.polls(terminal) { await preview.run() } else { await preview.refresh() }
        }
    }

    private struct RefreshKey: Equatable {
        let turn: UInt64
        let state: String?
        let live: Bool
        let agent: Bool
    }

    /// SF Symbol, VoiceOver word and short text (an exit code) for the pane's state.
    private var state: (symbol: String, word: String, tint: Color, text: String?)? {
        let activity = terminal.shellActivity
        if !terminal.isLive {
            let failed = activity != .exited(code: 0, signal: nil) && activity.endText != nil
            return ("power", activity.endText.map { "Exited, \($0)" } ?? "Exited", failed ? .red : .secondary, activity.endText)
        }
        switch terminal.status?.phase {
        case .blocked: return ("hand.raised.fill", "Needs you", .orange, nil)
        case .working: return ("sparkles", "Working", .secondary, nil)
        case .done: return ("checkmark.circle", "Done", .secondary, nil)
        default: break
        }
        if !terminal.isClaudeAgent, case .running = activity { return ("play.fill", "Running", .green, nil) }
        return nil
    }

    @ViewBuilder private var stateIcon: some View {
        if let state {
            HStack(spacing: 3) {
                Image(systemName: state.symbol)
                if let text = state.text { Text(text).monospacedDigit() }
            }
            .font(.caption)
            .foregroundStyle(state.tint)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.word)
        }
    }

    @ViewBuilder private var busyMark: some View {
        if busy { ProgressView().controlSize(.small).accessibilityLabel("Working on it") }
    }

    private var label: String {
        [terminal.paneTitle, state?.word, spaceName, busy ? "Working on it" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private var menu: some View {
        Menu {
            if let onOpenTerminal, Self.offersTerminal(terminal) {
                Button("Terminal", systemImage: "apple.terminal", action: onOpenTerminal)
            }
            Button("Stop", systemImage: "stop.circle", action: onStop)
            if let onRestart { Button("Restart…", systemImage: "arrow.clockwise", action: onRestart) }
            Button("Close…", systemImage: "xmark.circle", role: .destructive, action: onClose)
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: max(menuSize, 44), height: max(menuSize, 44)).contentShape(Rectangle())
        }
        .disabled(busy)
        .accessibilityLabel("Actions for \(terminal.paneTitle)")
    }

    /// Only Claude panes: a shell's card already opens its terminal.
    static func offersTerminal(_ terminal: Terminal) -> Bool { terminal.isClaudeAgent }
}

