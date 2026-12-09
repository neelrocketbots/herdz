import Foundation

/// Turns `terminal.read` text into plain lines for cards and the Terminal screen.
public enum ScreenText {
    /// Lines shown on a pane card.
    public static let previewLineCount = 8

    /// Removes CSI, OSC, DCS/SOS/PM/APC strings (7- and 8-bit), escapes with intermediates, and C0/C1 controls.
    /// Keeps `\n` and `\t`; `\r\n` and a lone `\r` become `\n`. An unterminated sequence at the end is dropped.
    /// A broken sequence never eats later text: a CSI ends at the first byte that can't be in one (kept, unless
    /// CAN/SUB), and a string ends at a line break or at an ESC that starts something other than ST.
    public static func stripANSI(_ text: String) -> String {
        let s = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < s.count {
            let v = s[i].value
            switch v {
            case 0x1B:
                i = skipEscape(s, from: i + 1)
            case 0x9B:
                i = skipCSI(s, from: i + 1)
            case 0x90, 0x98, 0x9D, 0x9E, 0x9F:
                i = skipString(s, from: i + 1)
            case 0x0D:
                out.append("\n")
                i += (i + 1 < s.count && s[i + 1].value == 0x0A) ? 2 : 1
            case 0x0A, 0x09:
                out.append(s[i])
                i += 1
            case 0x00...0x1F, 0x7F, 0x80...0x9F:
                i += 1
            default:
                out.append(s[i])
                i += 1
            }
        }
        return String(out)
    }

    /// Stripped lines, each without trailing whitespace, and without trailing blank lines.
    public static func lines(_ text: String) -> [String] {
        var result = stripANSI(text)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { trimTrailing($0) }
        while let last = result.last, last.isEmpty { result.removeLast() }
        return result
    }

    /// The last `maxLines` lines that have something on them.
    public static func preview(_ text: String, maxLines: Int = previewLineCount) -> [String] {
        Array(lines(text).filter { !$0.allSatisfy(\.isWhitespace) }.suffix(maxLines))
    }

    /// A Claude pane's card: what is above the input box (the conversation, not the status footer under it); with
    /// no input box (a dialog), the screen without its rules and key hints, so the question and its options fit.
    public static func agentPreview(_ text: String, maxLines: Int = previewLineCount) -> [String] {
        let all = lines(text)
        let body = ClaudeScreen.inputBoxMatch(all).map { Array(all[..<$0.top]) } ?? all
        return Array(body.filter { !$0.allSatisfy(\.isWhitespace) && !isChrome($0) }.suffix(maxLines))
    }

    /// Divider rules, the "Esc to cancel · Tab to amend" hint line, and right-aligned hints ("◐ medium · /effort"),
    /// which on a narrow card would show as a blank line.
    static func isChrome(_ line: String) -> Bool {
        if line.prefix(while: { $0 == " " }).count >= 40 { return true }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.count >= 10, t.allSatisfy({ "─╌━═-".contains($0) }) { return true }
        return ["Esc to ", "Enter to ", "Tab to amend"].contains { t.hasPrefix($0) }
    }

    /// Runs of whitespace (newlines included) become one space; ends trimmed.
    static func collapseWhitespace(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func trimTrailing(_ line: Substring) -> String {
        var end = line.endIndex
        while end > line.startIndex, line[line.index(before: end)].isWhitespace {
            end = line.index(before: end)
        }
        return String(line[..<end])
    }

    /// `i` is just past ESC. Returns the index after the sequence.
    private static func skipEscape(_ s: [Unicode.Scalar], from i: Int) -> Int {
        guard i < s.count else { return i }
        switch s[i] {
        case "[": return skipCSI(s, from: i + 1)
        case "]", "P", "X", "^", "_": return skipString(s, from: i + 1)
        default:
            // Intermediates (0x20–0x2F), then one final byte.
            var j = i
            while j < s.count, (0x20...0x2F).contains(s[j].value) { j += 1 }
            return min(j + 1, s.count)
        }
    }

    /// Parameters and intermediates (0x20–0x3F) up to and including the final byte (0x40–0x7E).
    /// Any other byte ends it unfinished: CAN/SUB are dropped with it, anything else is handled as normal text.
    private static func skipCSI(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var i = start
        while i < s.count {
            let v = s[i].value
            if (0x40...0x7E).contains(v) { return i + 1 }
            if v == 0x18 || v == 0x1A { return i + 1 }
            if !(0x20...0x3F).contains(v) { return i }
            i += 1
        }
        return i
    }

    /// OSC / DCS / SOS / PM / APC: up to BEL, ST (ESC \) or 8-bit ST.
    private static func skipString(_ s: [Unicode.Scalar], from start: Int) -> Int {
        var i = start
        while i < s.count {
            let v = s[i].value
            if v == 0x07 || v == 0x9C { return i + 1 }
            if v == 0x1B {
                // ST ends it; any other ESC starts a new sequence.
                return (i + 1 < s.count && s[i + 1] == "\\") ? i + 2 : i
            }
            if v == 0x0A || v == 0x0D { return i }
            if v == 0x18 || v == 0x1A { return i + 1 }
            i += 1
        }
        return i
    }
}
