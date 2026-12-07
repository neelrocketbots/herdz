import SwiftUI
import HerdieCore

struct Composer: View {
    @Bindable var model: ChatModel
    var body: some View {
        VStack(spacing: 6) {
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(model.isBlocked ? "Waiting for approval" : "Reply", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6).padding(10).background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    .accessibilityLabel("Message")
                    .disabled(model.isBlocked)
                if model.isWorking {
                    Button { Task { await model.stop() } } label: { Image(systemName: "stop.fill").frame(width: 36, height: 36) }
                        .buttonStyle(.glass).accessibilityLabel("Stop")
                        .disabled(model.isStopping)
                }
                Button { Task { await model.send() } } label: { Image(systemName: "arrow.up").frame(width: 36, height: 36) }
                    .buttonStyle(.glassProminent).accessibilityLabel("Send")
                    .disabled(model.isBlocked || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
