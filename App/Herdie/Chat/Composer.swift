import SwiftUI
import HerdieCore

struct Composer: View {
    @Bindable var model: ChatModel
    var focused: FocusState<Bool>.Binding
    var body: some View {
        VStack(spacing: 6) {
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(model.isBlocked ? "Waiting for approval" : "Reply", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6).padding(10).background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    .focused(focused)
                    .accessibilityLabel("Message")
                    .accessibilityAction(named: "Hide keyboard") { focused.wrappedValue = false }
                    .disabled(model.isBlocked)
                SendStopButton(model: model)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        // Swipe down on the input to hide the keyboard (the list also dismisses it interactively).
        .simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.height > 30, abs(g.translation.height) > abs(g.translation.width) {
                    focused.wrappedValue = false
                }
            }
        )
    }
}

/// Send and Stop in one place. Text in the input: Send (Claude queues it mid-turn). Just tapped: a
/// spinner while the send call is in flight, disabled so a double tap can't become a Stop.
/// Working with an empty input: Stop. Idle and empty: Send, disabled.
struct SendStopButton: View {
    @Bindable var model: ChatModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the icon last changed: taps in the next 600 ms are ignored, so a tap meant for the old icon
    /// doesn't land on the new one.
    @State private var changedAt = Date.distantPast
    @State private var stops = 0

    enum Mode: Equatable { case send, sending, stop, idle }

    private var mode: Mode { Self.mode(sending: model.isSending, draft: model.draft, working: model.isWorking) }

    static func mode(sending: Bool, draft: String, working: Bool) -> Mode {
        if sending { return .sending }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .send }
        if working { return .stop }
        return .idle
    }

    /// Whether a change of mode swaps what the button does or shows (to or from Stop or the spinner). Send and
    /// idle look the same, so typing the first character must not make a quick tap get ignored.
    static func armsTapGuard(from old: Mode, to new: Mode) -> Bool {
        old != new && [old, new].contains { $0 == .stop || $0 == .sending }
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
        .overlay { if model.isWorking || model.isBlocked { WorkingRing(paused: model.isBlocked) } }
        .tint(mode == .stop ? .red : .blue)
        .disabled(model.isBlocked || mode == .sending || mode == .idle || (mode == .stop && model.isStopping))
        .accessibilityLabel(mode == .stop ? "Stop Claude" : mode == .sending ? "Sending" : "Send")
        .accessibilityValue(model.isBlocked ? "Waiting for approval" : model.isWorking ? "Claude is working" : "")
        .sensoryFeedback(.impact(weight: .medium), trigger: stops)
        .onChange(of: mode) { old, new in if Self.armsTapGuard(from: old, to: new) { changedAt = .now } }
    }
}

/// A thin ring around Send/Stop while Claude works: spinning, or a still full ring under Reduce Motion.
/// Orange and still while a prompt waits for approval. Not hit-testable, so taps reach the button.
struct WorkingRing: View {
    var paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        let still = paused || reduceMotion
        Circle()
            .trim(from: 0, to: still ? 1 : 0.3)
            .stroke(paused ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .opacity(still ? 0.6 : 1)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .padding(-3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { spin = false; if !still { withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true } } }
            .onChange(of: still) { _, s in
                if s { withAnimation(nil) { spin = false } }
                else { withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true } }
            }
    }
}
