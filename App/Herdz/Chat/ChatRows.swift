import SwiftUI
import HerdzCore

extension EnvironmentValues {
    /// Whether the chat's agent is working: an open tool call then spins; otherwise it has no result.
    @Entry var agentWorking = false
    /// The tool call the blocked agent is asking about; its row waits for you rather than looking interrupted.
    @Entry var awaitingToolID: String? = nil
    /// Tool calls whose command still runs in the background: shown running, not done.
    @Entry var backgroundToolIDs: Set<String> = []
}

/// Which disclosure rows are open, by item id, so a recycled row keeps its state. `set` also tells the list
/// to hold its bottom anchor while the row resizes, so the tapped header stays where it is.
struct RowExpansion: Equatable {
    var open: Set<String> = []
    var set: (String, Bool) -> Void = { _, _ in }
    /// Equal when the open set is: the action is a fresh closure every time, and comparing it would
    /// re-render every row on every `ChatView` update.
    static func == (a: Self, b: Self) -> Bool { a.open == b.open }
    func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { open.contains(id) }, set: { set(id, $0) })
    }
}

extension EnvironmentValues {
    @Entry var rowExpansion = RowExpansion()
}

struct ChatItemRow: View {
    let item: ChatItem
    @Environment(\.rowExpansion) private var expansion
    @Environment(\.githubRepo) private var repo
    @Environment(Preferences.self) private var prefs
    var body: some View { content.messageActions(MessageCopy.text(for: item)) }

    @ViewBuilder private var content: some View {
        switch item {
        case .user(let id, let text, let images):
            HStack { Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    if images > 0 { PastedImageStrip(uuid: id, count: images) }
                    if !text.isEmpty {
                        UserMessageText(text: text).foregroundStyle(Color.userBubbleText).padding(.vertical, 10).padding(.horizontal, 14)
                            .background(Color.userBubble, in: .rect(cornerRadius: 20, style: .continuous))
                    }
                }
            }
            // Who said it. A container, not combined: links in the text stay reachable.
            .accessibilityElement(children: .contain)
            .accessibilityLabel("You")
        case .assistant(_, let text):
            ChatMarkdown(text: text, repo: repo, selectable: false, codeTheme: prefs.terminalTheme, copyCode: true).equatable().frame(maxWidth: .infinity, alignment: .leading)
                // A named container, so its headings, code and links stay separate elements.
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Claude")
        case .thinking(_, let text):
            DisclosureGroup(isExpanded: expansion.binding(item.id)) { Text(text).font(.footnote).foregroundStyle(.secondary) } label: {
                // A 44 pt row, named for VoiceOver; the icon alone stays the visible label.
                Image(systemName: "brain").frame(minHeight: 44, alignment: .leading).contentShape(.rect)
                    .accessibilityLabel("Thinking")
            }
            .font(.footnote).foregroundStyle(.secondary)
        case .compactSummary(_, let text):
            DisclosureGroup("Conversation compacted", isExpanded: expansion.binding(item.id)) { Text(text).font(.footnote) }.font(.footnote)
        case .tool(let call) where Transcript.subagentTools.contains(call.name):
            SubagentCard(call: call)
        case .tool(let call):
            ToolRow(call: call, expanded: expansion.binding(item.id))
        case .newSession:
            HStack { VStack { Divider() }; Text("New session").font(.caption).foregroundStyle(.secondary); VStack { Divider() } }
        case .command(_, let text):
            HStack { Spacer(minLength: 40)
                LinkedText(text: text).font(.callout.monospaced())
                    .foregroundStyle(Color.userBubbleText).padding(.vertical, 10).padding(.horizontal, 14)
                    .background(Color.userBubble, in: .rect(cornerRadius: 20, style: .continuous))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("You")
        case .notice(_, let title, let detail, let taskID):
            NoticeRow(title: title, detail: detail, taskID: taskID, expanded: expansion.binding(item.id))
        }
    }
}

/// A line Claude Code wrote itself (background task, teammate message, shell output); expandable when it has detail.
struct NoticeRow: View {
    let title: String
    let detail: String?
    var taskID: String? = nil
    @Binding var expanded: Bool
    @Environment(\.subagents) private var subagents
    @Environment(\.openSubagent) private var openSubagent
    var body: some View {
        if let id = NoticeLink.target(taskID: taskID, in: subagents) {
            // One control with one chevron: the subagent's own chat holds the report the detail would show.
            Button { openSubagent(id) } label: {
                HStack(spacing: 8) {
                    label.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the subagent")
        } else {
            notice
        }
    }
    @ViewBuilder private var notice: some View {
        if let detail {
            DisclosureGroup(isExpanded: $expanded) {
                LinkedText(text: detail).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(60).frame(maxWidth: .infinity, alignment: .leading)
            } label: { label }
            .tint(.secondary)
        } else {
            label
        }
    }
    private var label: some View {
        Label(title, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
    }
}

struct ToolRow: View {
    let call: ToolCall
    @Binding var expanded: Bool
    @Environment(\.openFile) private var openFile
    @Environment(\.agentWorking) private var agentWorking
    @Environment(\.awaitingToolID) private var awaitingToolID
    @Environment(\.backgroundToolIDs) private var backgroundToolIDs
    private var state: ToolState {
        ToolState(call, agentWorking: agentWorking, awaitingApproval: call.id == awaitingToolID, inBackground: backgroundToolIDs.contains(call.id))
    }
    var body: some View {
        // The collapsed row needs no diff; a Write's diff splits the whole file, so build it only when open.
        let s = ToolSummary(call, includeDiff: false)
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                let diff = ToolSummary(call).diff
                if !diff.isEmpty { DiffView(lines: diff) }
                if let result = call.result {
                    LinkedText(text: String(result.text.prefix(TranscriptParser.previewLimit))).font(.caption.monospaced()).foregroundStyle(result.isError ? .red : .secondary).lineLimit(40)
                }
            }
        } label: {
            HStack(spacing: 8) {
                StateIcon(state: StateSymbol(state)).accessibilityHidden(true).frame(minWidth: 20)
                VStack(alignment: .leading) {
                    Text(s.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    if let ref = ToolSummary.fileRef(call), let target = s.target {
                        Button { openFile(ref) } label: {
                            Text(target).font(.caption.monospaced()).foregroundStyle(Color.link).lineLimit(1).truncationMode(.head)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Open \((target as NSString).lastPathComponent)")
                        .accessibilityAddTraits(.isLink)
                    } else if let target = s.target {
                        Text(target).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    // Your answer, the plan's approval or feedback, or the note sent with a deny.
                    if let outcome = s.outcome {
                        Text(outcome).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(4)
                    }
                }
                Spacer()
            }
        }
        .tint(.secondary)
        .padding(10).card()
        .accessibilityValue(state.spoken)
    }
}

struct DiffView: View {
    let lines: [DiffLine]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.prefix(200).enumerated()), id: \.offset) { _, line in
                Text((line.kind == .added ? "+ " : line.kind == .removed ? "- " : "  ") + line.text)
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(line.kind == .added ? Color.green.opacity(0.18) : line.kind == .removed ? Color.red.opacity(0.18) : .clear)
            }
            if lines.count > 200 { Text("… \(lines.count - 200) more lines").font(.caption).foregroundStyle(.secondary) }
        }
        // One element, not one per line ("plus", "hyphen"); the action reads the lines with words for + and -.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ToolSummary.spokenDiff(lines))
        .accessibilityAction(named: "Read diff") {
            let spoken = lines.prefix(200).map { ($0.kind == .added ? "added: " : $0.kind == .removed ? "removed: " : "") + $0.text }
            AccessibilityNotification.Announcement(spoken.joined(separator: "\n").replacingOccurrences(of: "\u{200B}", with: "")).post()
        }
    }
}
