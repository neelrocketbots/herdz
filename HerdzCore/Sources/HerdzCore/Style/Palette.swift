import Foundation

/// Colours whose contrast matters, as `0xRRGGBB`. The app turns them into SwiftUI colours; tests check them.
public enum Palette {
    /// Allow: system green with black text (10.4:1). White on it was 2.0:1.
    public static let allowFill: UInt32 = 0x30D158
    public static let allowText: UInt32 = 0x000000
    /// Deny: a darker red with white text (5.4:1). White on system red was 3.4:1.
    public static let denyFill: UInt32 = 0xD70015
    public static let denyText: UInt32 = 0xFFFFFF
    /// "Needs your approval": system orange with black text (10.2:1). White on it was 2.1:1.
    public static let needsYouFill: UInt32 = 0xFF9F0A
    public static let needsYouText: UInt32 = 0x000000
    /// Code comments and line numbers on the code background (white at 9% over black, about #171717).
    public static let codeBackground: UInt32 = 0x171717
    public static let codeComment: UInt32 = 0x8B93A1
    public static let codeLineNumber: UInt32 = 0x9399A3
    /// A marked line in the file preview: green at 10% over the code background (about #1C2B25).
    public static let codeMarkedLine: UInt32 = 0x1C2B25

    /// State and link text on the app's backgrounds: black (dark) or white and grouped grey #F2F2F7 (light).
    /// System orange, green and the old link blue drop to about 2.2-2.6:1 on white, so light mode uses darker
    /// shades; Increase Contrast goes darker (light) or brighter (dark) still.
    public struct Ink: Equatable, Sendable {
        public var dark: UInt32, light: UInt32, darkHigh: UInt32, lightHigh: UInt32
        public func rgb(dark isDark: Bool, highContrast: Bool) -> UInt32 {
            isDark ? (highContrast ? darkHigh : dark) : (highContrast ? lightHigh : light)
        }
    }
    /// Needs you (blocked).
    public static let needsYou = Ink(dark: 0xFF9F0A, light: 0xB04600, darkHigh: 0xFFB340, lightHigh: 0x8F3700)
    /// Done, connected.
    public static let done = Ink(dark: 0x30D158, light: 0x1A7530, darkHigh: 0x30DB5B, lightHigh: 0x135E25)
    /// File paths and links in chat.
    public static let link = Ink(dark: 0x5AA2FF, light: 0x0A63C9, darkHigh: 0x8CBFFF, lightHigh: 0x004A9E)
    public static let inks = [needsYou, done, link]
    /// The backgrounds inks sit on.
    public static let darkBackgrounds: [UInt32] = [0x000000, 0x1C1C1E]
    public static let lightBackgrounds: [UInt32] = [0xFFFFFF, 0xF2F2F7]
}

/// WCAG 2 contrast.
public enum Contrast {
    /// The contrast ratio of two opaque colours, from 1 to 21.
    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ rgb: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((rgb >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }
}
