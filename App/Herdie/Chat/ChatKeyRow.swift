import SwiftUI
import HerdieCore

/// The chat's key row (esc, ctrl, alt, tab, ⇧tab, arrows, return, ^C by default; Settings › Key bar).
/// Off while blocked, offline, or while a press runs. No background of its own: it sits in the composer's inset.
struct ChatKeyRow: View {
    @Bindable var model: ChatModel
    let items: [KeyBarItem]

    var body: some View {
        KeyBar(items: items, latch: model.modifiers) { item in Task { await model.tapKeyBarItem(item) } }
            .disabled(model.isBlocked || model.isPressingKey)
            .opacity(model.isBlocked ? 0.4 : 1)
    }
}
