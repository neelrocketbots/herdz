import SwiftUI
import HerdieCore

/// Model, context, branch and PR above the chat, as icons with short values. Tap: the Terminal footer.
struct StatusStrip: View {
    let meter: ContextMeter?
    let repo: RepoStatus?
    let openFooter: (() -> Void)?

    var body: some View {
        if meter != nil || repo?.branch != nil || repo?.pullRequest != nil {
            Button { openFooter?() } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { modelAndContext; branchAndPR }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) { modelAndContext }
                        HStack(spacing: 12) { branchAndPR }
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .labelStyle(StripLabelStyle())
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(openFooter == nil)
            .accessibilityElement(children: .combine)
            .accessibilityHint(openFooter == nil ? "" : "Shows the bottom of the Mac's terminal")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private var modelAndContext: some View {
        if let meter {
            Label(meter.modelName, systemImage: "cpu")
                .accessibilityLabel("Model \(meter.modelName)")
            Label("\(meter.percent)%", systemImage: Self.gaugeSymbol(meter.percent))
                .foregroundStyle(meter.percent >= 80 ? .orange : .secondary)
                .accessibilityLabel("Context \(meter.percent) percent used, \(ContextMeter.short(meter.usedTokens)) of \(ContextMeter.short(meter.windowTokens)) tokens")
        }
    }

    @ViewBuilder private var branchAndPR: some View {
        if let branch = repo?.branch {
            Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1).truncationMode(.middle)
                .accessibilityLabel("Branch \(branch)")
        }
        if let pr = repo?.pullRequest {
            Label("#\(pr.number)", systemImage: Self.prSymbol(pr.state))
                .accessibilityLabel("Pull request \(pr.number), \(pr.state.lowercased())")
        }
    }

    /// A gauge that fills in steps with the context used.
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

/// Icon and value close together, so four of them fit one line.
private struct StripLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

/// The last lines of the Mac's terminal screen, monospaced and as shown there: Claude Code's
/// status line, mode, and rate-limit bars. Re-read every 2 s while open.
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
            .navigationTitle("Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Image(systemName: "terminal").accessibilityLabel("Mac")
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .task {
                while !Task.isCancelled {
                    if let read = await model.readFooter() { if read != lines { lines = read }; failed = false } else if lines == nil { failed = true }
                    try? await Task.sleep(for: TerminalFooter.refreshInterval)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
