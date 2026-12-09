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

    static let dialogLineCount = 30
    static let queueHint = "Press up to edit queued messages"

    public static func parse(_ text: String) -> ClaudeScreen {
        let lines = ScreenText.lines(text)
        let queued = lines.filter { let t = $0.trimmingCharacters(in: .whitespaces); return t.hasPrefix("⎿") && t.contains("Queued") }.count
        if let raw = inputBox(lines) {
            if raw == queueHint { return ClaudeScreen(input: "", hint: .editQueued, queuedCount: queued, dialog: nil) }
            // hc sends no colours, so a typed `Try "x"` can't be told from the dim hint; only the whole-line form counts.
            if isExampleHint(raw) {
                return ClaudeScreen(input: "", hint: .example, queuedCount: queued, dialog: nil)
            }
            return ClaudeScreen(input: raw, hint: nil, queuedCount: queued, dialog: nil)
        }
        let bottom = trimBlankEdges(Array(lines.suffix(dialogLineCount)))
        return ClaudeScreen(input: nil, hint: nil, queuedCount: queued, dialog: bottom.isEmpty ? nil : bottom)
    }

    /// `Try "…"` as the one whole line, with no quote inside.
    static func isExampleHint(_ raw: String) -> Bool {
        guard raw.hasPrefix("Try \""), raw.hasSuffix("\""), raw.count > 6, !raw.contains("\n") else { return false }
        return !raw.dropFirst(5).dropLast().contains("\"")
    }

    /// rule, `❯ text`, continuation lines indented two spaces, rule. The nearest rule above the bottom rule is the top,
    /// however long the draft. A picker (`❯ 1. …` with an Enter/Esc footer below) is not an input.
    static func inputBox(_ lines: [String]) -> String? { inputBoxMatch(lines)?.text }

    /// The input box's text and the line of its top rule.
    static func inputBoxMatch(_ lines: [String]) -> (top: Int, text: String)? {
        var bottom = lines.count - 1
        while bottom > 0 {
            defer { bottom -= 1 }
            guard isRule(lines[bottom]) else { continue }
            var top = bottom - 1
            while top >= 0, !isRule(lines[top]) { top -= 1 }
            guard top >= 0, bottom - top >= 2 else { continue }
            let first = lines[top + 1]
            guard first.hasPrefix("❯") else { continue }
            var head = first.dropFirst()
            if let c = head.first, c == " " || c == "\u{a0}" { head = head.dropFirst() }
            let rest = lines[(top + 2)..<bottom]
            guard rest.allSatisfy({ $0.isEmpty || $0.hasPrefix("  ") }) else { continue }
            // Only the Enter/Esc footer tells a picker from a numbered draft (whose next lines look like options).
            if head.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil,
               hasPickerFooter(lines[(bottom + 1)...]) { return nil }
            let all = [String(head)] + rest.map { String($0.dropFirst(min(2, $0.count))) }
            return (top, trailingTrimmed(all.joined(separator: "\n")))
        }
        return nil
    }

    static func hasPickerFooter(_ below: ArraySlice<String>) -> Bool {
        guard let t = below.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?.trimmingCharacters(in: .whitespaces) else { return false }
        return t.hasPrefix("Enter to") || t.hasPrefix("Esc to")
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
