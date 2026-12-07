import SwiftUI

/// Under a queued message: Send now and Edit (back into the draft). Icons only.
/// Send now interrupts Claude's running turn, so it asks first, in words.
struct QueuedActions: View {
    @Bindable var model: ChatModel
    @State private var confirmSendNow = false

    var body: some View {
        HStack(spacing: 0) {
            Button { confirmSendNow = true } label: {
                Image(systemName: "paperplane.circle").font(.title3).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Send now")
            .accessibilityHint("Interrupts Claude")
            Button { Task { await model.editQueued() } } label: {
                Image(systemName: "pencil.circle").font(.title3).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Edit")
            .accessibilityHint("Moves it back to your draft")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.blue)
        .disabled(model.isQueueActionBusy || model.isRetrying)
        .opacity(model.isQueueActionBusy || model.isRetrying ? 0.4 : 1)
        .confirmationDialog("Interrupt and send now?", isPresented: $confirmSendNow, titleVisibility: .visible) {
            Button("Send now", role: .destructive) { Task { await model.sendQueuedNow() } }
        }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-herdiePreviewQueuedConfirm") { confirmSendNow = true } }
        #endif
    }
}
