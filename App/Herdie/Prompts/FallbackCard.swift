import SwiftUI
import HerdieCore

/// A prompt Herdie can't answer here: the Mac's screen, Open Terminal (where it can be pushed), and Esc only where
/// Esc is known to be safe.
struct FallbackCard: View {
    let lines: [String]
    let canCancel: Bool
    let enabled: Bool
    /// Closes the sheet and shows the raw terminal; nil where it can't be pushed (no Terminal button).
    let openTerminal: (() -> Void)?
    /// Whose prompt it is: a subagent's is named under the header.
    var target: ApprovalTarget? = nil
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Answer on the Mac", systemImage: "macwindow")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if case .subagent(_, let description) = target?.source {
                SubagentAskLabel(description: description)
            }
            if !lines.isEmpty {
                // The Mac's screen: its numbered options are not buttons here.
                Label("Read only", systemImage: "eye")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityLabel("The Mac's screen, read only")
                // Capped like the dialog sheet: past it the columns only scroll sideways.
                DialogText(lines: lines).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(minHeight: 120, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if let openTerminal {
                PromptButton(title: "Terminal", symbol: "apple.terminal", spoken: "Open terminal", action: openTerminal)
            }
            if canCancel {
                PromptButton(title: "Cancel", symbol: "xmark", role: .deny, spoken: "Cancel the prompt", action: cancel)
                    .disabled(!enabled)
            }
        }
    }
}
