import SwiftUI
import HerdieCore

/// A subagent's conversation, read-only: the same rows as the chat, no composer.
struct SubagentChatView: View {
    let model: SubagentChatModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let agent = model.agent { SubagentHeader(agent: agent).padding(.bottom, 4) }
                ForEach(model.transcript.items) { item in
                    ChatItemRow(item: item).id(item.id)
                        .onAppear { if item.id == model.transcript.items.first?.id { model.topReached() } }
                }
                Color.clear.frame(height: 1).id("bottom")
            }
            .padding(.horizontal, 16)
        }
        .background(AppBackground())
        .defaultScrollAnchor(.bottom)
        .overlay {
            if !model.isLoaded {
                ProgressView().accessibilityLabel("Loading")
            } else if model.transcript.items.isEmpty {
                ContentUnavailableView(model.error ?? "Nothing yet", systemImage: "person.2")
            }
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.run() }
    }
}

/// Type, model and state of a subagent, above its conversation.
struct SubagentHeader: View {
    let agent: SubagentState
    var body: some View {
        HStack(spacing: 8) {
            SubagentPhaseBadge(phase: agent.phase)
            if let type = agent.meta?.agentType { Label(type, systemImage: "tag").accessibilityLabel("Type \(type)") }
            if let model = agent.meta?.model {
                Label(ModelContext.displayName(model), systemImage: "cpu").accessibilityLabel("Model \(ModelContext.displayName(model))")
            }
            Spacer()
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Running, quiet or done, as one icon (labelled for VoiceOver).
struct SubagentPhaseBadge: View {
    let phase: SubagentPhase
    var body: some View {
        let (symbol, color): (String, Color) = switch phase {
        case .running: ("circle.fill", .green)
        case .quiet: ("pause.circle.fill", .orange)
        case .done: ("checkmark.circle.fill", .secondary)
        }
        Image(systemName: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .symbolEffect(.pulse, isActive: phase == .running)
            .accessibilityLabel(SubagentLabels.phase(phase))
    }
}
