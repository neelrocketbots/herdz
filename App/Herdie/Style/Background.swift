import SwiftUI

/// App background. Default: pitch black.
struct AppBackground: View {
    var body: some View {
        Color.black.ignoresSafeArea()
    }
}

extension View {
    /// Content card material (`.mat` in the mockups).
    func card() -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
