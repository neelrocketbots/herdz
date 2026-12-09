import SwiftUI
import HerdieCore

/// A subagent's conversation, read-only: the same rows as the chat, no composer.
struct SubagentChatView: View {
    let model: SubagentChatModel
    /// Which disclosure rows are open, by item id (the rows are recycled).
    @State private var open: Set<String> = []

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
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .overlay {
            if !model.isLoaded {
                ProgressView().accessibilityLabel("Loading")
            } else if model.transcript.items.isEmpty {
                // Icon first, short copy: a failed read shows the warning, an empty one the people.
                VStack(spacing: 8) {
                    Image(systemName: model.error == nil ? "person.2" : "exclamationmark.triangle").font(.largeTitle)
                    if let error = model.error { Text(error).font(.footnote) }
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(model.error ?? "Nothing yet")
            }
        }
        .environment(\.rowExpansion, RowExpansion(open: open, set: { id, isOpen in
            if isOpen { open.insert(id) } else { open.remove(id) }
        }))
        .environment(\.agentWorking, model.agent?.phase == .running)
        .environment(\.awaitingToolID, model.awaitingToolID)
        .copiedFlashHost()
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.run() }
    }
}

/// Type, model and state of a subagent, above its conversation.
struct SubagentHeader: View {
    let agent: SubagentState
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            SubagentPhaseBadge(phase: agent.phase)
            SubagentTypeModel(type: agent.meta?.agentType, model: agent.meta?.model)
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
