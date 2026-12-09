import SwiftUI
import HerdzCore

/// The subagent screen's composer. Herdz types only into the main agent's terminal, so a message here goes to the
/// main agent, asking it to pass the text on with `SendMessage` (`SubagentRelay`). Same guards as the chat's composer:
/// not while it waits for an approval or offline, and queued by Claude Code while the main agent works.
struct RelayComposer: View {
    let main: ChatModel
    let agentID: String
    @Environment(AppModel.self) private var app
    @State private var text = ""
    @State private var sending = false
    /// "Sent" for a few seconds after a message went.
    @State private var sentAt: Date?
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isOnline: Bool { app.connectionState?.isOnline ?? false }
    private var canSend: Bool {
        isOnline && !sending && !main.isBlocked && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: sentAt == nil ? "arrow.turn.up.right" : "checkmark")
                Text(note)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 4)
            .accessibilityElement(children: .combine)
            if let error = main.error, error != ActionError.offline.message {
                Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(main.isBlocked ? "Waiting for approval" : "Message subagent", text: $text, axis: .vertical)
                    .lineLimit(1...5).padding(.vertical, 11).padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .focused($focused)
                    .disabled(main.isBlocked)
                    .accessibilityLabel("Message subagent")
                    .accessibilityHint("Sent via the main agent")
                    .accessibilityAction(named: "Hide keyboard") { focused = false }
                Button { Task { await send() } } label: {
                    // The chat composer's Send: a bronze circle with a white arrow, dimmed until there is something to send.
                    ZStack {
                        Circle().fill(Color.accentFill)
                        if sending {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up").font(.body.weight(.semibold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .opacity(canSend || sending ? 1 : 0.45)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel(sending ? "Sending" : "Send via the main agent")
            }
        }
        .padding(8)
        // The chat composer's floating glass card.
        .glassEffect(.regular, in: .rect(cornerRadius: ComposerStyle.cardRadius, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 4)
        .task(id: sentAt) {
            guard sentAt != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { sentAt = nil }
        }
    }

    /// Shorter at accessibility sizes, where the full note takes four lines above the field.
    private var note: String {
        let large = typeSize.isAccessibilitySize
        if sentAt != nil { return large ? "Sent" : "Sent to the main agent" }
        if large { return "Via main agent" }
        return main.isWorking ? "Sent via the main agent · queued while it works" : "Sent via the main agent"
    }

    private func send() async {
        guard canSend else { return }
        sending = true
        defer { sending = false }
        let typed = text
        if await main.relay(to: agentID, text: typed) {
            // Only what was sent: anything typed meanwhile stays.
            if text == typed { text = "" }
            sentAt = .now
            UIAccessibility.post(notification: .announcement, argument: "Sent to the main agent")
        }
    }
}

/// A user message: plain, or, when it is a relayed message for a subagent, its text under a "to <subagent>" tag.
struct UserMessageText: View {
    let text: String
    var body: some View {
        if let relay = SubagentRelay.parse(text) {
            VStack(alignment: .leading, spacing: 4) {
                Label("to \(relay.description)", systemImage: "arrow.turn.up.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityLabel("To subagent \(relay.description), via the main agent")
                LinkedText(text: relay.text)
            }
        } else {
            LinkedText(text: text)
        }
    }
}
