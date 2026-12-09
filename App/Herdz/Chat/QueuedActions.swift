import SwiftUI

/// Under a queued message: one menu with Send now and Edit (back into the draft), named in words.
/// Send now interrupts Claude's running turn, so it asks first.
struct QueuedActions: View {
    @Bindable var model: ChatModel
    @State private var confirmSendNow = false

    var body: some View {
        Menu {
            Button("Send now", systemImage: "paperplane") { confirmSendNow = true }
                .accessibilityHint("Interrupts Claude")
            Button("Edit", systemImage: "pencil") { Task { await model.editQueued() } }
                .accessibilityHint("Moves it back to your draft")
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel("Queued message actions")
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentInk)
        .disabled(model.isQueueActionBusy || model.isRetrying)
        .opacity(model.isQueueActionBusy || model.isRetrying ? 0.4 : 1)
        .confirmationDialog("Interrupt and send now?", isPresented: $confirmSendNow, titleVisibility: .visible) {
            Button("Send now", role: .destructive) { Task { await model.sendQueuedNow() } }
        }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-herdzPreviewQueuedConfirm") { confirmSendNow = true } }
        #endif
    }
}
