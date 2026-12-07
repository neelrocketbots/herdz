import SwiftUI
import HerdieCore

extension Color {
    /// `0xRRGGBB`, as in the mockups.
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: opacity)
    }
}

/// Code colours from `mockup/GlassFiles.dc.html`.
enum SyntaxStyle {
    static let plain = Color(rgb: 0xC3C7CD)
    static let keyword = Color(rgb: 0xC792EA)
    static let string = Color(rgb: 0x7BE3B6)
    static let comment = Color(rgb: Palette.codeComment)
    static let number = Color(rgb: 0xFFC266)
    static let lineNumber = Color(rgb: Palette.codeLineNumber)
    static let lineMark = Color(rgb: 0x4BE0A4)

    static func color(_ kind: SyntaxToken.Kind) -> Color {
        switch kind {
        case .plain: plain
        case .keyword: keyword
        case .string: string
        case .comment: comment
        case .number: number
        }
    }

    static func attributed(_ tokens: [SyntaxToken]) -> AttributedString {
        var out = AttributedString()
        for token in tokens {
            var piece = AttributedString(token.text)
            piece.foregroundColor = color(token.kind)
            out += piece
        }
        return out
    }
}
