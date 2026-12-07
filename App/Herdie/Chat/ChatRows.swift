import SwiftUI
import HerdieCore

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
    var body: some View {
        switch item {
        case .user(_, let text, let images):
            HStack { Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    if images > 0 { Label("\(images) photo\(images == 1 ? "" : "s")", systemImage: "photo").font(.caption).foregroundStyle(.secondary) }
                    if !text.isEmpty { LinkedText(text: text).padding(10).background(.blue.opacity(0.35), in: .rect(cornerRadius: 16)) }
                }
            }
        case .assistant(_, let text):
            ChatMarkdown(text: text, repo: repo).equatable().frame(maxWidth: .infinity, alignment: .leading)
        case .thinking(_, let text):
            DisclosureGroup(isExpanded: expansion.binding(item.id)) { Text(text).font(.footnote).foregroundStyle(.secondary) } label: {
                Image(systemName: "brain").accessibilityLabel("Thinking")
            }
            .font(.footnote).foregroundStyle(.secondary)
        case .compactSummary(_, let text):
            DisclosureGroup("Conversation compacted", isExpanded: expansion.binding(item.id)) { Text(text).font(.footnote) }.font(.footnote)
        case .tool(let call):
            ToolRow(call: call, expanded: expansion.binding(item.id))
        case .newSession:
            HStack { VStack { Divider() }; Text("New session").font(.caption).foregroundStyle(.secondary); VStack { Divider() } }
        case .command(_, let text):
            HStack { Spacer(minLength: 40)
                LinkedText(text: text).font(.callout.monospaced()).textSelection(.enabled)
                    .padding(10).background(.blue.opacity(0.25), in: .rect(cornerRadius: 16))
            }
        case .notice(_, let title, let detail):
            NoticeRow(title: title, detail: detail, expanded: expansion.binding(item.id))
        }
    }
}

/// A line Claude Code wrote itself (background task, teammate message, shell output); expandable when it has detail.
struct NoticeRow: View {
    let title: String
    let detail: String?
    @Binding var expanded: Bool
    var body: some View {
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
    var body: some View {
        let s = ToolSummary(call)
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                if !s.diff.isEmpty { DiffView(lines: s.diff) }
                if let result = call.result {
                    LinkedText(text: String(result.text.prefix(TranscriptParser.previewLimit))).font(.caption.monospaced()).foregroundStyle(result.isError ? .red : .secondary).lineLimit(40)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(call.result?.isError == true ? .red : .secondary)
                VStack(alignment: .leading) {
                    Text(s.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    if let ref = ToolSummary.fileRef(call), let target = s.target {
                        Button { openFile(ref) } label: {
                            Text(target).font(.caption.monospaced()).foregroundStyle(Color(rgb: 0x5AA2FF)).lineLimit(1).truncationMode(.head)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Open \((target as NSString).lastPathComponent)")
                        .accessibilityAddTraits(.isLink)
                    } else if let target = s.target {
                        Text(target).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if call.result == nil { ProgressView().controlSize(.mini) }
            }
        }
        .tint(.secondary)
        .padding(10).card()
    }
    private var icon: String { call.result == nil ? "hourglass" : (call.result!.isError ? "xmark.circle" : "checkmark.circle") }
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
    }
}
