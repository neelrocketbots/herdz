import SwiftUI
import UIKit
import HerdzCore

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

/// "2 subagents · 1 command running", just above the composer while anything runs; opens `ActivitySheet`.
/// No band of its own: it sits in the bottom bar, on the bar's own background. Empty when nothing runs.
struct ActivityRunningLine: View {
    let subagents: SubagentSnapshot
    let tasks: [BackgroundCommand]
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let agents = subagents.runningCount
        let commands = tasks.count(where: \.isRunning)
        if agents + commands > 0 {
            Button(action: open) {
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.green)
                        .symbolEffect(.pulse, isActive: !reduceMotion)
                    if typeSize.isAccessibilitySize {
                        // The words take three lines at these sizes: counts with their symbols instead (VoiceOver reads the words).
                        HStack(spacing: 12) {
                            if agents > 0 { Label("\(agents)", systemImage: "person.2.fill") }
                            if commands > 0 { Label("\(commands)", systemImage: "terminal") }
                        }
                        .labelStyle(CompactLabelStyle())
                        .font(.footnote.weight(.medium).monospacedDigit())
                    } else {
                        Text(ActivityLabels.runningLine(subagents: agents, commands: commands))
                            .font(.footnote.weight(.medium).monospacedDigit())
                            .multilineTextAlignment(.center)
                    }
                    Image(systemName: "chevron.up").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Slim: the 44 pt target reaches into the composer's own top padding.
            .padding(.bottom, -8)
            .accessibilityLabel(ActivityLabels.button(subagents: agents, tasks: commands))
            .accessibilityHint("Shows subagents and background commands")
            .accessibilityIdentifier("activity-running-line")
            .transition(.opacity)
        }
    }
}

enum ActivityLabels {
    static func button(subagents: Int, tasks: Int) -> String {
        var parts: [String] = []
        if subagents > 0 { parts.append(SubagentLabels.running(subagents)) }
        if tasks > 0 { parts.append("\(tasks) background command\(tasks == 1 ? "" : "s") running") }
        return parts.isEmpty ? "Activity" : parts.joined(separator: ", ")
    }

    /// "2 subagents · 1 command running"; empty when nothing runs.
    static func runningLine(subagents: Int, commands: Int) -> String {
        var parts: [String] = []
        if subagents > 0 { parts.append("\(subagents) subagent\(subagents == 1 ? "" : "s")") }
        if commands > 0 { parts.append("\(commands) command\(commands == 1 ? "" : "s")") }
        return parts.isEmpty ? "" : parts.joined(separator: " · ") + " running"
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

    /// The short end state: "exit 0", "exit 2", "Stopped", "Failed"; nil while running.
    static func outcome(_ state: BackgroundCommand.State) -> String? {
        switch state {
        case .running: nil
        case .done: "exit 0"
        case .stopped: "Stopped"
        case .failed(let code?): "exit \(code)"
        case .failed(nil): "Failed"
        }
    }

    static func status(_ status: SubagentSummary.Status) -> String {
        switch status {
        case .running: "Running"
        case .quiet: "No recent activity"
        case .done: "Done"
        case .failed: "Failed"
        }
    }

    static func tools(_ n: Int) -> String { "\(n) tool call\(n == 1 ? "" : "s")" }
}

/// Subagents (running first) and background commands, each a row. A subagent opens its chat; a command its output.
struct ActivitySheet: View {
    let model: ChatModel
    let openSubagent: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []

    var body: some View {
        let agents = model.subagents.agents.filter { $0.phase != .done } + model.subagents.agents.filter { $0.phase == .done }
        let tasks = model.backgroundTasks
        NavigationStack(path: $path) {
            List {
                if !agents.isEmpty {
                    Section("Subagents") {
                        ForEach(agents) { agent in
                            Button { openSubagent(agent.id) } label: {
                                SubagentActivityRow(agent: agent, summary: model.subagentSummary(agent), clock: model.macNow)
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                if !tasks.isEmpty {
                    Section("Background") {
                        ForEach(tasks) { task in
                            NavigationLink(value: task.id) {
                                BackgroundTaskRow(task: task, info: model.backgroundInfo[task.id], clock: model.macNow)
                            }
                        }
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                if let task = model.backgroundTasks.first(where: { $0.id == id }) { BackgroundOutputView(model: model, task: task) }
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
        // Times and last lines: read while the sheet is open, often while something runs.
        .task {
            await model.refreshSubagents(tails: model.isBlocked ? .unfinished : .running)
            while !Task.isCancelled {
                await model.refreshBackgroundInfo()
                let running = model.backgroundTasks.contains(where: \.isRunning)
                try? await Task.sleep(for: running ? .seconds(2) : .seconds(10))
            }
        }
        #if DEBUG
        .onChange(of: model.backgroundTasks.first?.id, initial: true) { _, id in
            // `-herdzPreviewBackgroundOutput`: the first command's output, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-herdzPreviewBackgroundOutput"), let id, path.isEmpty { path = [id] }
        }
        #endif
    }
}

/// Re-renders every second while `running`, for a ticking clock; otherwise once.
struct Ticking<Content: View>: View {
    let running: Bool
    @ViewBuilder let content: (Date) -> Content
    var body: some View {
        if running {
            TimelineView(.periodic(from: .now, by: 1)) { context in content(context.date) }
        } else {
            content(.now)
        }
    }
}

/// Time and tool calls as two small labelled symbols.
struct ActivityFacts: View {
    var seconds: Int?
    var toolUses: Int?
    var body: some View {
        HStack(spacing: 10) {
            if let seconds {
                Label(ShortDuration.text(seconds), systemImage: "timer")
                    .accessibilityLabel(ShortDuration.spoken(seconds))
            }
            if let toolUses {
                Label("\(toolUses)", systemImage: "wrench.and.screwdriver")
                    .accessibilityLabel(ActivityLabels.tools(toolUses))
            }
        }
        .labelStyle(CompactLabelStyle())
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Icon and title with a small gap, the icon a step smaller.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title }
    }
}

/// The trailing chevron of a row that opens a screen, as a `NavigationLink` draws it.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

private struct SubagentActivityRow: View {
    let agent: SubagentState
    let summary: SubagentSummary
    let clock: (Date) -> TimeInterval

    var body: some View {
        let description = agent.meta?.description ?? "Subagent"
        let kind = [summary.type, summary.model.map(ModelContext.displayName)].compactMap { $0 }.joined(separator: " · ")
        let detail = summary.isFinished ? summary.reportFirstLine : agent.lastLine
        Ticking(running: summary.status == .running && summary.started != nil) { date in
            let seconds = seconds(at: date)
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(description).font(.subheadline.weight(.medium)).lineLimit(2)
                        Spacer(minLength: 4)
                        SubagentStatusBadge(status: summary.status)
                    }
                    if !kind.isEmpty { Text(kind).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    ActivityFacts(seconds: seconds, toolUses: summary.toolUses)
                    if let detail {
                        Text(detail).font(summary.isFinished ? .caption : .caption.monospaced())
                            .foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                RowChevron()
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([description, ActivityLabels.status(summary.status), kind.isEmpty ? nil : kind,
                                 seconds.map(ShortDuration.spoken), summary.toolUses.map(ActivityLabels.tools), detail]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint("Opens its conversation")
            .accessibilityAddTraits(.isButton)
        }
    }

    private func seconds(at date: Date) -> Int? {
        if summary.status == .running, let started = summary.started { return max(0, Int(clock(date)) - Int(started)) }
        return summary.seconds
    }
}

private struct BackgroundTaskRow: View {
    let task: BackgroundCommand
    let info: BackgroundFileInfo?
    let clock: (Date) -> TimeInterval

    var body: some View {
        Ticking(running: task.isRunning && info != nil) { date in
            let seconds = info?.seconds(running: task.isRunning, now: Int64(clock(date)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(task.label).font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 4)
                    BackgroundStateBadge(state: task.state)
                }
                if task.label != task.command {
                    Text(task.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                ActivityFacts(seconds: seconds)
                if let line = info?.lastLine {
                    Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([task.label, ActivityLabels.state(task.state), seconds.map(ShortDuration.spoken), info?.lastLine]
                .compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint("Shows its output")
        }
    }
}

/// Running (a spinner), or how it ended: "exit 0" with a check, a failing exit code in the attention colour, Stopped.
struct BackgroundStateBadge: View {
    let state: BackgroundCommand.State
    var body: some View {
        HStack(spacing: 4) {
            switch state {
            case .running:
                ProgressView().controlSize(.mini)
                Text("Running")
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.done)
                Text("exit 0")
            case .stopped:
                Image(systemName: "stop.circle")
                Text("Stopped")
            case .failed:
                Image(systemName: "xmark.octagon.fill")
                Text(ActivityLabels.outcome(state) ?? "Failed")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Self.failed(state) ? Color.needsYou : .secondary)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ActivityLabels.state(state))
    }
}

extension BackgroundStateBadge {
    static func failed(_ state: BackgroundCommand.State) -> Bool { if case .failed = state { true } else { false } }
}

/// Running, quiet, done or failed, as one icon (labelled for VoiceOver).
struct SubagentStatusBadge: View {
    let status: SubagentSummary.Status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let (symbol, color): (String, Color) = switch status {
        case .running: ("circle.fill", .green)
        case .quiet: ("pause.circle.fill", .orange)
        case .done: ("checkmark.circle.fill", .secondary)
        case .failed: ("xmark.octagon.fill", .needsYou)
        }
        Image(systemName: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .symbolEffect(.pulse, isActive: status == .running && !reduceMotion)
            .accessibilityLabel(ActivityLabels.status(status))
    }
}

/// The end of a background command's output file, read-only. Reloads every second while the command runs and
/// follows the end, unless the reader scrolled up. Copy takes what is shown.
struct BackgroundOutputView: View {
    let model: ChatModel
    let task: BackgroundCommand
    @State private var text: String?
    @State private var failed = false
    /// At the end: new output scrolls into view. Off once the reader scrolls up, on again back at the end.
    @State private var following = true
    @State private var atEnd = true
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lines = 200

    /// The command as the transcript has it now (its state changes while this screen is open).
    private var current: BackgroundCommand { model.backgroundTasks.first(where: { $0.id == task.id }) ?? task }

    var body: some View {
        let current = current
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let text {
                        Text(text.isEmpty ? "No output" : text)
                            .font(.caption.monospaced()).foregroundStyle(text.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        OutputEnd(task: current, info: model.backgroundInfo[current.id], clock: model.macNow)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding()
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(following ? .bottom : nil, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height - g.contentInsets.bottom >= g.contentSize.height - 40
            } action: { _, end in atEnd = end }
            .onScrollPhaseChange { _, phase in if phase == .idle { following = atEnd } }
            .onChange(of: text) { _, _ in
                if following { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !following, text != nil {
                    Button {
                        following = true
                        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("end", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(16)
                    .accessibilityLabel("Follow output")
                }
            }
        }
        .background(AppBackground())
        .overlay {
            if failed { ContentUnavailableView("Output unavailable", systemImage: "doc.questionmark") }
            else if text == nil { ProgressView() }
        }
        .navigationTitle(task.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = text ?? ""
                    copied = true
                    UIAccessibility.post(notification: .announcement, argument: "Copied")
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(minWidth: 44, minHeight: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .disabled(text?.isEmpty ?? true)
                .accessibilityLabel("Copy output")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
        }
        .task {
            // Every second while it runs (two small reads over the open connection), then one last read once it ends.
            while !Task.isCancelled {
                do { text = try await model.backgroundOutput(self.current, lines: Self.lines); failed = false } catch { failed = text == nil }
                guard self.current.isRunning else { break }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: current.isRunning) { await model.refreshBackgroundInfo() }
    }
}

/// Under the output: still running (and for how long), or how it ended.
private struct OutputEnd: View {
    let task: BackgroundCommand
    let info: BackgroundFileInfo?
    let clock: (Date) -> TimeInterval
    var body: some View {
        Ticking(running: task.isRunning && info != nil) { date in
            let seconds = info?.seconds(running: task.isRunning, now: Int64(clock(date)))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    BackgroundStateBadge(state: task.state)
                    if let seconds { ActivityFacts(seconds: seconds) }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 4) {
                    BackgroundStateBadge(state: task.state)
                    if let seconds { ActivityFacts(seconds: seconds) }
                }
            }
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .combine)
        }
    }
}
