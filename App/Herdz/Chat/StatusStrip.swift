import SwiftUI
import HerdzCore

/// Symbols for the chat's context meter and pull request (the More menu's info section).
enum StatusSymbols {
    static func gaugeSymbol(_ percent: Int) -> String {
        switch percent {
        case ..<34: "gauge.with.dots.needle.0percent"
        case ..<67: "gauge.with.dots.needle.33percent"
        case ..<90: "gauge.with.dots.needle.67percent"
        default: "gauge.with.dots.needle.100percent"
        }
    }

    static func prSymbol(_ state: String) -> String {
        switch state {
        case "MERGED": "arrow.triangle.merge"
        case "CLOSED": "xmark.circle"
        default: "arrow.triangle.pull"
        }
    }
}

/// The bottom of the Mac's terminal (the context ring and More › Status line open it).
struct TerminalFooterSheet: View {
    let model: ChatModel
    @State private var lines: [String]?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                if let lines {
                    Text(lines.joined(separator: "\n"))
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize()
                        .padding()
                        .accessibilityLabel(lines.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: ". "))
                }
            }
            .overlay {
                if lines == nil {
                    if failed {
                        ContentUnavailableView("Can't read the screen", systemImage: "terminal")
                    } else {
                        ProgressView()
                    }
                }
            }
            // Words, not a bare icon: what the sheet shows.
            .navigationTitle("Status line")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .task {
                var unchanged = 0
                while !Task.isCancelled {
                    if let read = await model.readFooter() {
                        unchanged = read == lines ? unchanged + 1 : 0
                        if read != lines { lines = read }
                        failed = false
                    } else if lines == nil { failed = true }
                    // The footer moves slowly: read less often while it stays the same (`PollPace`).
                    let wait = PollPace.delay(base: TerminalFooter.refreshInterval, unchanged: unchanged, saving: DataSaver.isOn)
                    do { try await Task.sleep(for: wait) } catch { break }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
