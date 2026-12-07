import SwiftUI
import UIKit
import HerdieCore

/// The text a chat row copies and shares.
enum MessageCopy {
    static func text(for item: ChatItem) -> String? {
        switch item {
        case .user(_, let text, _), .assistant(_, let text), .thinking(_, let text), .command(_, let text),
             .compactSummary(_, let text):
            return text
        case .notice(_, let title, let detail, _):
            return [title, detail].compactMap { $0 }.joined(separator: "\n")
        case .tool(let call):
            let s = ToolSummary(call, includeDiff: false)
            let head = s.target ?? s.title
            guard let result = call.result?.text, !result.isEmpty else { return head }
            return head + "\n\n" + result
        case .newSession:
            return nil
        }
    }
}

extension View {
    /// Long press: Copy, Share and Select (a sheet with selectable text). Nothing for rows without text.
    func messageActions(_ text: String?) -> some View { modifier(MessageActions(text: text)) }
}

private struct MessageActions: ViewModifier {
    let text: String?
    @State private var selecting = false

    @ViewBuilder func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                    ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button("Select", systemImage: "selection.pin.in.out") { selecting = true }
                }
                .sheet(isPresented: $selecting) { SelectableTextSheet(text: text) }
        } else {
            content
        }
    }
}

/// A message's text, selectable: the chat rows themselves keep long press for the menu.
struct SelectableTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Top right of a code block: copies the code, and shows a check for a moment.
struct CodeCopyButton: View {
    let code: String
    var tint: Color = .secondary
    @State private var copies = 0
    @State private var done = false

    var body: some View {
        Button {
            UIPasteboard.general.string = code
            copies += 1
            done = true
        } label: {
            Image(systemName: done ? "checkmark" : "doc.on.doc").font(.footnote)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .accessibilityLabel(done ? "Copied" : "Copy code")
        .haptic(.success, trigger: copies)
        .task(id: copies) {
            guard done else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { done = false }
        }
    }
}

/// What a file preview's Share sends: the text when the whole file is loaded, else where it is; or the image.
enum FileShare: Equatable {
    case text(String)
    case path(String)
    case image

    static func make(content: FilePreviewModel.Content, path: String) -> FileShare? {
        switch content {
        case .lines(let w):
            return w.firstLine == 1 && w.lastLine >= w.totalLines ? .text(w.lines.joined(separator: "\n")) : .path(path)
        case .unsupported: return .path(path)
        case .image: return .image
        case .loading, .failed: return nil
        }
    }
}
