import SwiftUI

/// App background: pitch black in dark, white in light.
/// (`systemBackground` is #1C1C1E in elevated dark contexts, so it is not used.)
struct AppBackground: View {
    var body: some View {
        Color.appBackground.ignoresSafeArea()
    }
}

extension Color {
    static let appBackground = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
}

extension View {
    /// Content card material (`.mat` in the mockups).
    func card() -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
