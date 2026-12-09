import Foundation

/// The bottom of a terminal's screen, as the Mac shows it: Claude Code's input box, status line,
/// mode line and rate-limit bars. Shown raw, because their format changes between Claude Code versions.
public enum TerminalFooter {
    public static let lineCount = 12
    /// How often the open footer sheet re-reads the screen.
    public static let refreshInterval: Duration = .seconds(2)

    /// The last `count` lines of the screen, ANSI-stripped, without trailing blank lines.
    /// Blank lines between kept lines stay, so the layout matches the Mac.
    public static func lines(_ screen: String, count: Int = lineCount) -> [String] {
        Array(ScreenText.lines(screen).suffix(count))
    }

    /// The visible screen only (`lines: 0`): no history, so the read stays small.
    public static func read(terminal: String, client: HCClient) async throws -> String {
        let r = try await client.call("terminal.read", ["terminal": .string(terminal), "lines": .int(0)])
        return r["text"]?.stringValue ?? ""
    }
}
