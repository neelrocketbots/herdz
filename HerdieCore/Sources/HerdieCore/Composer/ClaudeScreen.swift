import Foundation

/// What Claude Code's screen says about its input, from `terminal.read` text. hc sends no colours, so the
/// typed draft, the ghost suggestion and the static hints look the same; only position and wording tell them apart.
public struct ClaudeScreen: Equatable, Sendable {
    public enum Hint: Equatable, Sendable { case example, editQueued }
    /// The input box's text. "" when empty or showing a static hint. Nil: no input box on screen.
    public var input: String?
    public var hint: Hint?
    /// Queued messages shown above the box.
    public var queuedCount: Int
    /// The bottom of the screen when there is no input box (a dialog); nil otherwise or when blank.
    public var dialog: [String]?

    public var hasDialog: Bool { dialog != nil }
    public var hasQueue: Bool { queuedCount > 0 || hint == .editQueued }

    /// The input box sits within this many lines of the bottom (status lines are below it).
    static let searchDepth = 30
    static let maxInputLines = 12
    static let dialogLineCount = 30
    static let queueHint = "Press up to edit queued messages"

    public static func parse(_ text: String) -> ClaudeScreen {
        let lines = ScreenText.lines(text)
        let queued = lines.filter { let t = $0.trimmingCharacters(in: .whitespaces); return t.hasPrefix("⎿") && t.contains("Queued") }.count
        if let raw = inputBox(lines) {
            if raw == queueHint { return ClaudeScreen(input: "", hint: .editQueued, queuedCount: queued, dialog: nil) }
            if raw.hasPrefix("Try \""), raw.hasSuffix("\""), !raw.contains("\n") {
                return ClaudeScreen(input: "", hint: .example, queuedCount: queued, dialog: nil)
            }
            return ClaudeScreen(input: raw, hint: nil, queuedCount: queued, dialog: nil)
        }
        let bottom = trimBlankEdges(Array(lines.suffix(dialogLineCount)))
        return ClaudeScreen(input: nil, hint: nil, queuedCount: queued, dialog: bottom.isEmpty ? nil : bottom)
    }

    /// rule, `❯ text`, continuation lines indented two spaces, rule. A picker row (`❯ 1. …`) is not an input.
    static func inputBox(_ lines: [String]) -> String? {
        let low = max(0, lines.count - searchDepth)
        var bottom = lines.count - 1
        while bottom > low {
            defer { bottom -= 1 }
            guard isRule(lines[bottom]) else { continue }
            var top = bottom - 1
            while top >= low, bottom - top - 1 <= maxInputLines, !isRule(lines[top]) { top -= 1 }
            guard top >= low, isRule(lines[top]), bottom - top >= 2 else { continue }
            let first = lines[top + 1]
            guard first.hasPrefix("❯") else { continue }
            var head = first.dropFirst()
            if let c = head.first, c == " " || c == "\u{a0}" { head = head.dropFirst() }
            if head.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil { return nil }
            let rest = lines[(top + 2)..<bottom]
            guard rest.allSatisfy({ $0.isEmpty || $0.hasPrefix("  ") }) else { continue }
            let all = [String(head)] + rest.map { String($0.dropFirst(min(2, $0.count))) }
            return trailingTrimmed(all.joined(separator: "\n"))
        }
        return nil
    }

    static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count >= 20 && t.allSatisfy { $0 == "─" }
    }

    static func trailingTrimmed(_ s: String) -> String {
        var s = Substring(s)
        while let last = s.last, last.isWhitespace { s = s.dropLast() }
        return String(s)
    }

    static func trimBlankEdges(_ lines: [String]) -> [String] {
        var l = lines[...]
        while let f = l.first, f.trimmingCharacters(in: .whitespaces).isEmpty { l = l.dropFirst() }
        while let b = l.last, b.trimmingCharacters(in: .whitespaces).isEmpty { l = l.dropLast() }
        return Array(l)
    }
}
