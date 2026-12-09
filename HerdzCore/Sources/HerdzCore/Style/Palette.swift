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
    /// The app's accent, bronze: links, file paths, selected controls (the asset catalog's `AccentColor` holds the
    /// same values). Browner and darker than needs-you orange, so the two never read as one colour.
    public static let accent = Ink(dark: 0xC89260, light: 0x845A2F, darkHigh: 0xDDAA78, lightHigh: 0x6E4A26)
    /// File paths and links in chat: the accent.
    public static let link = accent
    public static let inks = [needsYou, done, link]
    /// A filled bronze control (Send) under white: deeper than the dark ink, which is 2.7:1 under white.
    public static let accentFill = (dark: UInt32(0x9C6A3A), light: UInt32(0x845A2F))
    public static let accentFillText: UInt32 = 0xFFFFFF
    /// The chat's background in dark: a warm near-black, not pure black.
    public static let chatBackgroundDark: UInt32 = 0x141414
    /// Your messages: a neutral raised grey, not the accent.
    public static let userBubble = (dark: UInt32(0x2B2A28), light: UInt32(0xEDECE9))
    public static let userBubbleText = (dark: UInt32(0xF1EDE7), light: UInt32(0x1D1B18))
    /// The backgrounds inks sit on (app, grouped, chat, and your bubble, which can hold links).
    public static let darkBackgrounds: [UInt32] = [0x000000, 0x1C1C1E, chatBackgroundDark, userBubble.dark]
    public static let lightBackgrounds: [UInt32] = [0xFFFFFF, 0xF2F2F7, userBubble.light]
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
