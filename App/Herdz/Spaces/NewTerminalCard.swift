import SwiftUI

/// The dashed "+ Terminal" card under a tab's panes.
struct NewTerminalCard: View {
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isWorking { ProgressView().controlSize(.small) } else { Image(systemName: "plus") }
                Text("Terminal")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.secondary)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityLabel(isWorking ? "Opening a terminal" : "New terminal in this tab")
    }
}
