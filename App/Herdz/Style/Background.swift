import SwiftUI
import UIKit
import HerdzCore

/// App background: pitch black in dark, white in light.
/// (`systemBackground` is #1C1C1E in elevated dark contexts, so it is not used.)
struct AppBackground: View {
    var body: some View {
        Color.appBackground.ignoresSafeArea()
    }
}

extension Color {
    static let appBackground = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })

    /// State and link colours that stay readable in light mode and follow Increase Contrast (`Palette.Ink`).
    static let needsYou = Color(ink: Palette.needsYou)
    static let done = Color(ink: Palette.done)
    static let link = Color(ink: Palette.link)
    /// Bronze, as text (`AccentColor` in the asset catalog holds the same shades; this one is checked by tests).
    static let accentInk = Color(ink: Palette.accent)
    /// A filled bronze control with a white glyph (Send, prominent buttons).
    static let accentFill = Color(light: Palette.accentFill.light, dark: Palette.accentFill.dark)
    /// The chat's background: warm near-black in dark, white in light.
    static let chatBackground = Color(light: 0xFFFFFF, dark: Palette.chatBackgroundDark)
    /// Your messages: a neutral raised grey with off-white (dark) or near-black (light) text.
    static let userBubble = Color(light: Palette.userBubble.light, dark: Palette.userBubble.dark)
    static let userBubbleText = Color(light: Palette.userBubbleText.light, dark: Palette.userBubbleText.dark)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }

    init(ink: Palette.Ink) {
        self.init(uiColor: UIColor { traits in
            let rgb = ink.rgb(dark: traits.userInterfaceStyle == .dark, highContrast: traits.accessibilityContrast == .high)
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }
}

/// The chat's background (`Color.chatBackground`).
struct ChatBackground: View {
    var body: some View {
        Color.chatBackground.ignoresSafeArea()
    }
}

extension View {
    /// Content card (`.mat` in the mockups): material in dark; in light, where a thin material on white
    /// vanishes, the grouped grey. A hairline edge in light and with Increase Contrast.
    func card() -> some View { modifier(CardStyle()) }
}

private struct CardStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let high = contrast == .increased
        content
            .background(scheme == .dark ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color(uiColor: .secondarySystemBackground)), in: shape)
            .overlay {
            if scheme == .light || high { shape.strokeBorder(Color(uiColor: .separator), lineWidth: high ? 1 : 0.5) }
        }
    }
}
