import SwiftUI
import HerdieCore

/// Spoken labels for the subagent icons.
enum SubagentLabels {
    static func running(_ n: Int) -> String { "\(n) subagent\(n == 1 ? "" : "s") running" }
    static func phase(_ phase: SubagentPhase) -> String {
        switch phase {
        case .running: "Running"
        case .quiet: "No recent activity"
        case .done: "Done"
        }
    }
}

extension SubagentLabels {
    /// The card's one VoiceOver label.
    static func card(description: String, type: String?, model: String?, phase: SubagentPhase?) -> String {
        var parts = ["Subagent: \(description)"]
        if let type { parts.append("type \(type)") }
        if let model { parts.append("model \(model)") }
        if let phase { parts.append(Self.phase(phase)) }
        return parts.joined(separator: ", ")
    }
}

/// Which notices link to a subagent: only a known id.
enum NoticeLink {
    static func target(taskID: String?, in snapshot: SubagentSnapshot) -> String? {
        guard let taskID, snapshot.agent(id: taskID) != nil else { return nil }
        return taskID
    }
}

/// Open a subagent's chat by agent id. Set by `ChatView`.
struct OpenSubagentAction: Sendable {
    let handler: @MainActor @Sendable (String) -> Void
    @MainActor func callAsFunction(_ id: String) { handler(id) }
}

extension EnvironmentValues {
    /// The chat's subagents, for cards and notice links.
    @Entry var subagents = SubagentSnapshot.empty
    @Entry var openSubagent = OpenSubagentAction { _ in }
}

/// An `Agent` / `Task` call: what the subagent was asked, its type, model and state, and its latest line.
/// Tapping opens its own chat once Herdie has found its transcript.
struct SubagentCard: View {
    let call: ToolCall
    @Environment(\.subagents) private var subagents
    @Environment(\.openSubagent) private var openSubagent

    var body: some View {
        let agent = subagents.agent(for: call)
        let description = agent?.meta?.description ?? call.input["description"]?.stringValue ?? "Subagent"
        let type = agent?.meta?.agentType ?? call.input["subagent_type"]?.stringValue
        let model = agent?.meta?.model ?? call.input["model"]?.stringValue
        let phase = agent?.phase ?? (call.result == nil ? .running : nil)
        Button {
            if let agent { openSubagent(agent.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(description).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    Spacer(minLength: 4)
                    if let phase { SubagentPhaseBadge(phase: phase) }
                    if agent != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true) }
                }
                HStack(spacing: 10) {
                    if let type { Label(type, systemImage: "tag").accessibilityLabel("Type \(type)") }
                    if let model { Label(ModelContext.displayName(model), systemImage: "cpu").accessibilityLabel("Model \(ModelContext.displayName(model))") }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let line = agent?.lastLine {
                    Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(agent == nil)
        .padding(10).card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(SubagentLabels.card(description: description, type: type, model: model.map(ModelContext.displayName), phase: phase))
        .accessibilityHint(agent == nil ? "" : "Opens its conversation")
    }
}
