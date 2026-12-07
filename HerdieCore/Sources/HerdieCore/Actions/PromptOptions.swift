import Foundation

/// The numbered options of the prompt at the bottom of a Claude Code screen, e.g. `❯ 1. Yes` / `2. Yes, and …` / `3. No`.
///
/// Digits mean different things on different prompts (on a plan prompt `1` turns on auto mode for the
/// whole session; `3` is No on a Write prompt but auto mode on a Bash one), so Allow picks its digit from
/// the labels on screen and never sends one blind.
public enum PromptOptions {
    public struct Option: Equatable, Sendable {
        public var number: Int
        public var label: String
    }

    /// The last block of options on screen, numbered 1, 2, 3… with the `❯` cursor on one of them.
    /// Numbered lines above it (a plan's markdown, a file preview) are not options. Empty when there is none.
    public static func parse(_ screen: String) -> [Option] {
        let lines = ScreenText.lines(screen)
        var block: [Option] = []
        var sawCursor = false
        for line in lines.reversed() {
            guard let (number, label, cursor) = optionLine(line) else { continue }
            if let first = block.first, number != first.number - 1 { block = []; sawCursor = false }
            block.insert(Option(number: number, label: label), at: 0)
            sawCursor = sawCursor || cursor
            if number == 1 { break }
        }
        guard sawCursor, block.first?.number == 1 else { return [] }
        return block
    }

    /// The digit for a plain, one-time "yes": `Yes`, or on a plan prompt `Yes, manually approve edits`.
    /// Nil when the screen offers neither, so nothing that changes modes or writes rules is pressed.
    public static func allowOnceKey(_ screen: String) -> String? {
        parse(screen).first { $0.label == "Yes" || $0.label.hasPrefix("Yes, manually approve edits") }
            .map { String($0.number) }
    }

    private static func optionLine(_ line: String) -> (Int, String, Bool)? {
        var s = Substring(line).drop { $0 == " " }
        var cursor = false
        if s.first == "❯" { cursor = true; s = s.dropFirst().drop { $0 == " " } }
        let digits = s.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2, let n = Int(digits) else { return nil }
        s = s.dropFirst(digits.count)
        guard s.hasPrefix(". ") else { return nil }
        let label = s.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : (n, label, cursor)
    }
}
