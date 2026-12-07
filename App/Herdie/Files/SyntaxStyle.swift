import SwiftUI
import HerdieCore

extension Color {
    /// `0xRRGGBB`, as in the mockups.
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: opacity)
    }
}

/// The file preview's marked-line colour; code colours come from `TerminalTheme`.
enum SyntaxStyle {
    static let lineMark = Color(rgb: 0x4BE0A4)
}
