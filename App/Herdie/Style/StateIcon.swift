import SwiftUI
import HerdieCore

/// A state's icon (`StateSymbol`): a small spinner while working, otherwise its symbol, orange for Needs you
/// and red for Failed. Reads as the state's word.
struct StateIcon: View {
    let state: StateSymbol
    var body: some View {
        Group {
            if state == .working {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: state.symbol).foregroundStyle(tint)
            }
        }
        .accessibilityLabel(state.spoken)
    }

    private var tint: Color {
        switch state {
        case .needsYou: .needsYou
        case .failed: .red
        default: .secondary
        }
    }
}
