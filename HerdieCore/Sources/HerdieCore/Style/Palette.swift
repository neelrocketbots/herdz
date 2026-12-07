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
