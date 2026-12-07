import SwiftUI
import HerdieCore

/// The commands matching the draft, above the input. Tap fills the draft.
struct SlashList: View {
    let commands: [SlashCommand]
    let pick: (SlashCommand) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(commands) { c in
                    Button { pick(c) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("/" + c.name).font(.callout.monospaced().weight(.semibold)).lineLimit(1)
                                if !c.summary.isEmpty { Text(c.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            }
                            Spacer(minLength: 0)
                            if let icon = Self.icon(c) { Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.spoken(c))
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 240)
        .fixedSize(horizontal: false, vertical: true)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 16))
    }

    static func icon(_ c: SlashCommand) -> String? {
        if c.opensDialog { return "macwindow" }
        switch c.source {
        case .builtin: return nil
        case .project: return "folder"
        case .user: return "person"
        case .plugin: return "puzzlepiece.extension"
        }
    }

    static func spoken(_ c: SlashCommand) -> String {
        [c.name, c.summary.isEmpty ? nil : c.summary, c.opensDialog ? "opens a dialog on your Mac" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}
