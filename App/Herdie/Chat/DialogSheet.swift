import SwiftUI
import HerdieCore

/// The dialog open in the terminal (`/model`, `/config`, …), read from the screen, with the keys to drive it.
/// The footer sheet's layout plus the key bar. Re-read while open; closes itself once the input box is back.
struct DialogSheet: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                if let lines = model.dialog {
                    Text(lines.joined(separator: "\n"))
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize()
                        .padding()
                        .accessibilityLabel(lines.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: ". "))
                }
            }
            .defaultScrollAnchor(.topLeading)
            .navigationTitle("Dialog")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Image(systemName: "macwindow").accessibilityLabel("Dialog on your Mac")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(1) }
                    KeyBar(keys: KeyBar.dialogKeys, escapeSymbol: true) { key in Task { await model.pressDialogKey(key) } }
                        .disabled(model.isPressingDialogKey)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: TerminalFooter.refreshInterval)
                    if !model.isPressingDialogKey { await model.checkForDialog() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onChange(of: model.dialog == nil) { _, gone in if gone { dismiss() } }
    }
}

/// Above the composer while a dialog is open on the Mac: show it, or Esc it.
struct DialogChip: View {
    let open: () -> Void
    let escape: () -> Void
    var busy = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                Image(systemName: "macwindow").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Show dialog on your Mac")
            Button(action: escape) {
                Image(systemName: "escape").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Escape dialog")
            .disabled(busy)
        }
        .buttonStyle(.glass)
        .padding(.top, 4)
    }
}
