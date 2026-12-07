import SwiftUI
import HerdieCore

struct Composer: View {
    @Bindable var model: ChatModel
    var focused: FocusState<Bool>.Binding
    var body: some View {
        VStack(spacing: 6) {
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
            ComposerStatus(model: model)
            HStack(alignment: .bottom, spacing: 8) {
                if focused.wrappedValue {
                    Button { focused.wrappedValue = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 36, height: 36)
                    }
                    .buttonStyle(.glass).accessibilityLabel("Hide keyboard")
                }
                TextField(model.isBlocked ? "Waiting for approval" : "Reply", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6).padding(10).background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    .focused(focused)
                    .accessibilityLabel("Message")
                    .disabled(model.isBlocked)
                SendStopButton(model: model)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// Send and Stop in one place. Text in the input: Send (Claude queues it mid-turn). Just tapped: a
/// spinner until the message shows in the transcript, disabled so a double tap can't become a Stop.
/// Working with an empty input: Stop. Idle and empty: Send, disabled.
struct SendStopButton: View {
    @Bindable var model: ChatModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the icon last changed: taps in the next 600 ms are ignored, so a tap meant for the old icon
    /// doesn't land on the new one.
    @State private var changedAt = Date.distantPast
    @State private var stops = 0

    enum Mode: Equatable { case send, sending, stop, idle }

    private var mode: Mode {
        if !model.pendingSends.isEmpty { return .sending }
        if !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .send }
        if model.isWorking { return .stop }
        return .idle
    }

    var body: some View {
        let mode = mode
        Button {
            guard Date.now.timeIntervalSince(changedAt) >= 0.6 else { return }
            switch mode {
            case .send: Task { await model.send() }
            case .stop: stops += 1; Task { await model.stop() }
            case .sending, .idle: break
            }
        } label: {
            Group {
                if mode == .sending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: mode == .stop ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title2)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(.glass)
        .tint(mode == .stop ? .red : .blue)
        .disabled(model.isBlocked || mode == .sending || mode == .idle || (mode == .stop && model.isStopping))
        .accessibilityLabel(mode == .stop ? "Stop Claude" : mode == .sending ? "Sending" : "Send")
        .sensoryFeedback(.impact(weight: .medium), trigger: stops)
        .onChange(of: mode) { changedAt = .now }
    }
}

/// What the agent is doing, as one small icon above the input: approval, the running tool, or thinking.
/// Idle shows nothing. Lives in the composer so its changes don't touch the message list.
struct ComposerStatus: View {
    let model: ChatModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let state {
            Image(systemName: state.icon)
                .symbolEffect(.pulse, options: .repeating, isActive: state.busy && !reduceMotion)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(state.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
                .accessibilityLabel(state.label)
        }
    }

    private var state: (icon: String, label: String, tint: Color, busy: Bool)? {
        if model.isBlocked { return ("hand.raised.fill", "Waiting for approval", .orange, false) }
        guard model.isWorking else { return nil }
        if let tool = model.transcript.pendingToolUse {
            return (Self.icon(forTool: tool.name), "Running \(tool.name)", .secondary, true)
        }
        return ("brain", "Claude is thinking", .secondary, true)
    }

    static func icon(forTool name: String) -> String {
        switch name {
        case "Bash", "BashOutput", "KillShell": "terminal"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil"
        case "Read": "doc.text"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        case "TodoWrite": "checklist"
        default: "wrench.and.screwdriver"
        }
    }
}
