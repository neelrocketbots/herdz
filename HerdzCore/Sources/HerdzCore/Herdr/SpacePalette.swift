import Foundation

/// A stable colour per space: FNV-1a (32-bit) of the space id into a fixed palette.
/// Swift's `hashValue` is seeded per launch, so it would recolour spaces on every start.
public enum SpacePalette {
    /// sRGB, picked to read on black glass. The order is part of the contract: reordering recolours every space.
    /// Amber is left out on purpose: it is the Needs-you colour.
    public static let colors: [UInt32] = [
        0x5AA2FF, // blue
        0x8B7CF6, // violet
        0xD27CF0, // orchid
        0xF06BA8, // pink
        0xFF7A6B, // coral
        0x4BE0A4, // mint
        0x38C6E0, // cyan
        0xA6D85B, // lime
    ]

    public static func fnv1a(_ text: String) -> UInt32 {
        var hash: UInt32 = 0x811C_9DC5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    public static func index(for key: String) -> Int { Int(fnv1a(key) % UInt32(colors.count)) }

    public static func color(for key: String) -> UInt32 { colors[index(for: key)] }
}
