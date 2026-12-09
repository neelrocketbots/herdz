import SwiftUI
import UIKit
import HerdieCore

extension TerminalTheme {
    var backgroundColor: Color { Color(rgb: background) }
    var foregroundColor: Color { Color(rgb: foreground) }
    var lineNumberColor: Color { Color(rgb: lineNumber) }

    func color(_ kind: SyntaxToken.Kind) -> Color {
        switch kind {
        case .plain: Color(rgb: foreground)
        case .keyword: Color(rgb: keyword)
        case .string: Color(rgb: string)
        case .comment: Color(rgb: comment)
        case .number: Color(rgb: number)
        }
    }

    func attributed(_ tokens: [SyntaxToken]) -> AttributedString {
        var out = AttributedString()
        for token in tokens {
            var piece = AttributedString(token.text)
            piece.foregroundColor = color(token.kind)
            out += piece
        }
        return out
    }
}

/// The device's own monospaced fonts (no bundled fonts). "" is the system's (SF Mono).
@MainActor
enum TerminalFonts {
    static func families() -> [String] {
        UIFont.familyNames.filter { family in
            UIFont.fontNames(forFamilyName: family).contains {
                UIFont(name: $0, size: 12)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true
            }
        }
        .sorted()
    }

    static func font(family: String, size: CGFloat) -> Font {
        if family.isEmpty || UIFont(name: family, size: size) == nil { return .system(size: size, design: .monospaced) }
        return .custom(family, fixedSize: size)
    }
}

extension View {
    /// Settings > Font at its size, scaled with Dynamic Type like `.caption`. `sizeOffset` for smaller uses (cards).
    func terminalFont(sizeOffset: CGFloat = 0) -> some View { modifier(TerminalFontModifier(sizeOffset: sizeOffset)) }
}

private struct TerminalFontModifier: ViewModifier {
    @Environment(Preferences.self) private var prefs
    /// 12 at the default text size; grows and shrinks with Dynamic Type.
    @ScaledMetric(relativeTo: .caption) private var scaled: CGFloat = 12
    let sizeOffset: CGFloat
    /// Growth stops here (about the first accessibility size): past it a terminal fits a few columns and is
    /// unreadable as a grid. Settings > Font size still goes beyond.
    static let maxScale: CGFloat = 1.6

    func body(content: Content) -> some View {
        let size = max(6, (CGFloat(prefs.terminalFontSize) + sizeOffset) * min(scaled / 12, Self.maxScale))
        content.font(TerminalFonts.font(family: prefs.terminalFont, size: size))
    }
}
