import SwiftUI
import HerdieCore

/// The toolbar's count of what runs beside the chat: subagents and background commands. Opens `ActivitySheet`.
struct ActivityButton: View {
    let subagents: SubagentSnapshot
    let tasks: [BackgroundCommand]
    let open: () -> Void

    var body: some View {
        let running = subagents.runningCount + tasks.count(where: \.isRunning)
        Button(action: open) {
            // Not a Label: a toolbar shows a label's icon only.
            HStack(spacing: 4) {
                Image(systemName: subagents.agents.isEmpty ? "terminal" : "person.2.fill")
                if running > 0 { Text("\(running)").font(.footnote.monospacedDigit().weight(.semibold)) }
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(ActivityLabels.button(subagents: subagents.runningCount, tasks: tasks.count(where: \.isRunning)))
        .accessibilityHint("Shows subagents and background commands")
    }
}

enum ActivityLabels {
    static func button(subagents: Int, tasks: Int) -> String {
        var parts: [String] = []
        if subagents > 0 { parts.append(SubagentLabels.running(subagents)) }
        if tasks > 0 { parts.append("\(tasks) background command\(tasks == 1 ? "" : "s") running") }
        return parts.isEmpty ? "Activity" : parts.joined(separator: ", ")
    }

    static func state(_ state: BackgroundCommand.State) -> String {
        switch state {
        case .running: "Running"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed(let code?): "Failed, exit \(code)"
        case .failed(nil): "Failed"
        }
    }
}

/// Subagents (running first) and background commands, each a row. A subagent opens its chat; a command its output.
struct ActivitySheet: View {
    let model: ChatModel
    let openSubagent: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let agents = model.subagents.agents.filter { $0.phase != .done } + model.subagents.agents.filter { $0.phase == .done }
        let tasks = model.backgroundTasks
        let now = Date(timeIntervalSince1970: TimeInterval(model.subagents.now))
        NavigationStack {
            List {
                if !agents.isEmpty {
                    Section("Subagents") {
                        ForEach(agents) { agent in
                            Button { openSubagent(agent.id) } label: { SubagentActivityRow(agent: agent, now: now) }
                                .foregroundStyle(.primary)
                        }
                    }
                }
                if !tasks.isEmpty {
                    Section("Background") {
                        ForEach(tasks) { task in
                            NavigationLink { BackgroundOutputView(model: model, task: task) } label: { BackgroundTaskRow(task: task) }
                        }
                    }
                }
            }
            .overlay {
                if agents.isEmpty, tasks.isEmpty { ContentUnavailableView("Nothing running", systemImage: "checkmark.circle") }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SubagentActivityRow: View {
    let agent: SubagentState
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let description = agent.meta?.description ?? "Subagent"
        let modified = Date(timeIntervalSince1970: TimeInterval(agent.modified))
        ActivityRowLayout {
            VStack(alignment: .leading, spacing: 3) {
                Text(description).font(.subheadline.weight(.medium)).lineLimit(2)
                if let line = agent.lastLine {
                    Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            Text(CompactAge.text(since: modified, now: now)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            SubagentPhaseBadge(phase: agent.phase)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([description, SubagentLabels.phase(agent.phase), "active \(CompactAge.spoken(since: modified, now: now))",
                             agent.lastLine].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens its conversation")
        .accessibilityAddTraits(.isButton)
    }
}

private struct BackgroundTaskRow: View {
    let task: BackgroundCommand
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ActivityRowLayout {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.label).font(.subheadline.weight(.medium)).lineLimit(2)
                if task.label != task.command {
                    Text(task.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            if task.isRunning { ProgressView().controlSize(.mini).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 } }
            Text(ActivityLabels.state(task.state)).font(.caption).foregroundStyle(task.isFailed ? Color.needsYou : .secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(task.label), \(ActivityLabels.state(task.state))")
        .accessibilityHint("Shows its output")
    }
}

/// Side by side; stacked at accessibility sizes, where the state would squeeze the name to a word.
private struct ActivityRowLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout { content }
    }
}

private extension BackgroundCommand {
    var isFailed: Bool { if case .failed = state { true } else { false } }
}

/// The end of a background command's output file, read-only. Reloads while the command runs.
struct BackgroundOutputView: View {
    let model: ChatModel
    let task: BackgroundCommand
    @State private var text: String?
    @State private var failed = false

    var body: some View {
        ScrollView {
            if let text {
                Text(text.isEmpty ? "No output" : text)
                    .font(.caption.monospaced()).foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        }
        .defaultScrollAnchor(.bottom)
        .overlay {
            if failed { ContentUnavailableView("Output unavailable", systemImage: "doc.questionmark") }
            else if text == nil { ProgressView() }
        }
        .navigationTitle(task.label)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            repeat {
                do { text = try await model.backgroundOutput(task); failed = false } catch { failed = text == nil }
                try? await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled && model.backgroundTasks.first(where: { $0.id == task.id })?.isRunning == true
        }
    }
}
