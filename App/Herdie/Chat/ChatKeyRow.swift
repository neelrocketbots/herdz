import SwiftUI
import HerdieCore

/// The chat's key row (esc, ctrl, alt, tab, ⇧tab, arrows, return, ^C by default; Settings › Key bar).
/// Off (dimmed) while blocked, offline, or while a key, send, queue action or dialog key runs. No background of its own: it sits in the composer's inset.
struct ChatKeyRow: View {
    @Bindable var model: ChatModel
    let items: [KeyBarItem]

    var body: some View {
        KeyBar(items: items, latch: model.modifiers) { item in Task { await model.tapKeyBarItem(item) } }
            .disabled(model.isBlocked || !model.canPressKey)
            .opacity(model.isBlocked || !model.canPressKey ? 0.4 : 1)
            // Dimmed says why only to the eye: tell VoiceOver too.
            .accessibilityHint(model.isBlocked ? "Waiting for approval" : "")
    }
}
