/// A built-in terminal and code palette (Settings › Terminal theme), as `0xRRGGBB`.
public struct TerminalTheme: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let isLight: Bool
    public let background: UInt32
    public let foreground: UInt32
    public let keyword: UInt32
    public let string: UInt32
    public let comment: UInt32
    public let number: UInt32
    public let lineNumber: UInt32

    /// Every colour drawn as text on `background`.
    public var textColours: [UInt32] { [foreground, keyword, string, comment, number, lineNumber] }

    public static let herdie = TerminalTheme(id: "herdie", name: "Herdie", isLight: false, background: Palette.codeBackground,
        foreground: 0xC3C7CD, keyword: 0xC792EA, string: 0x7BE3B6, comment: Palette.codeComment, number: 0xFFC266,
        lineNumber: Palette.codeLineNumber)
    public static let tokyoNight = TerminalTheme(id: "tokyo-night", name: "Tokyo Night", isLight: false, background: 0x1A1B26,
        foreground: 0xC0CAF5, keyword: 0xBB9AF7, string: 0x9ECE6A, comment: 0x7F89B5, number: 0xFF9E64, lineNumber: 0x7F89B5)
    public static let solarizedDark = TerminalTheme(id: "solarized-dark", name: "Solarized Dark", isLight: false, background: 0x002B36,
        foreground: 0x93A1A1, keyword: 0x859900, string: 0x2AA198, comment: 0x839496, number: 0xE36AA6, lineNumber: 0x839496)
    public static let dracula = TerminalTheme(id: "dracula", name: "Dracula", isLight: false, background: 0x282A36,
        foreground: 0xF8F8F2, keyword: 0xFF79C6, string: 0xF1FA8C, comment: 0x8A93C4, number: 0xBD93F9, lineNumber: 0x8A93C4)
    public static let githubLight = TerminalTheme(id: "github-light", name: "GitHub Light", isLight: true, background: 0xFFFFFF,
        foreground: 0x24292F, keyword: 0xCF222E, string: 0x0A3069, comment: 0x6E7781, number: 0x0550AE, lineNumber: 0x6E7781)

    public static let all: [TerminalTheme] = [.herdie, .tokyoNight, .solarizedDark, .dracula, .githubLight]

    /// The saved id's theme; Herdie when it is gone.
    public static func named(_ id: String) -> TerminalTheme { all.first { $0.id == id } ?? .herdie }
}
