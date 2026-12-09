import Foundation

/// Long URLs and paths have no spaces, so a line can only break before them: the link jumps to the next
/// line and leaves a gap. A zero-width space after `/ . ? & = - _ # :` lets the text wrap inside the link.
/// Only the shown text changes; the link target stays the same. Code spans are never touched.
public enum BreakableLinks {
    static let zwsp: Character = "\u{200B}"
    static let breakAfter: Set<Character> = ["/", ".", "?", "&", "=", "-", "_", "#", ":", ","]
    static let minLength = 20

    /// `s` with break chances, or `s` unchanged when it is short or has spaces.
    public static func breakable(_ s: some StringProtocol) -> String {
        guard s.count >= minLength, !s.contains(where: \.isWhitespace) else { return String(s) }
        var out = ""
        out.reserveCapacity(s.count + s.count / 4)
        var it = s.makeIterator(), cur = it.next()
        while let c = cur {
            let next = it.next()
            out.append(c)
            if breakAfter.contains(c), let next, !breakAfter.contains(next) { out.append(zwsp) }
            cur = next
        }
        return out
    }

    // `[text](dest)` with no nested brackets, and bare scheme URLs.
    private static let link = try! NSRegularExpression(pattern: #"\[([^\[\]\n]+)\]\(([^()\s]+|<[^>\n]+>)\)"#)
    private static let bare = try! NSRegularExpression(pattern: #"(?<![\w(<\[`])https?://[^\s<>`\[\]]+"#)
    private static let codeSpan = try! NSRegularExpression(pattern: #"(`+).+?\1"#)

    /// Chat markdown with break chances in long link texts and bare URLs. Fenced code is left alone,
    /// and bare URLs inside code spans stay as typed.
    public static func rewrite(_ markdown: String) -> String {
        guard markdown.contains("](") || markdown.contains("://") else { return markdown }
        var out: [String] = []
        var fence: (char: Character, count: Int)?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let open = fence {
                if MarkdownLinks.closesFence(trimmed, open) { fence = nil }
                out.append(String(line))
            } else if let opening = MarkdownLinks.fenceRun(trimmed) {
                fence = opening
                out.append(String(line))
            } else {
                out.append(rewriteLine(String(line)))
            }
        }
        return out.joined(separator: "\n")
    }

    static func rewriteLine(_ line: String) -> String {
        let ns = line as NSString
        let all = NSRange(location: 0, length: ns.length)
        var edits: [(NSRange, String)] = []
        let links = link.matches(in: line, range: all)
        let codes = codeSpan.matches(in: line, range: all).map(\.range)
        for m in links where !codes.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            let text = ns.substring(with: m.range(at: 1))
            // Code spans are what people copy: no invisible characters in them.
            guard !text.contains("`") else { continue }
            let shown = breakable(text)
            if shown != text { edits.append((m.range(at: 1), shown)) }
        }
        let taken = links.map(\.range) + codes
        for m in bare.matches(in: line, range: all) where !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            var url = ns.substring(with: m.range)
            // Like GFM autolinks: trailing punctuation belongs to the sentence.
            // A `)` belongs to the URL when it closes a `(` inside it.
            while let last = url.last {
                if last == ")" {
                    guard url.filter({ $0 == ")" }).count > url.filter({ $0 == "(" }).count else { break }
                } else if !".,;:!?'\"*_~".contains(last) { break }
                url.removeLast()
            }
            guard url.count >= minLength else { continue }
            let range = NSRange(location: m.range.location, length: (url as NSString).length)
            edits.append((range, "[\(escape(breakable(url)))](<\(url)>)"))
        }
        var s = line
        for (r, text) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            if let range = Range(r, in: s) { s.replaceSubrange(range, with: text) }
        }
        return s
    }

    /// Link text is markdown: keep URL characters literal.
    static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            if "\\`*_[]<>!".contains(c) { out.append("\\") }
            out.append(c)
        }
        return out
    }

    /// Plain text with break chances in its link runs.
    public static func breakLinks(in a: inout AttributedString) {
        let runs = a.runs.compactMap { $0.link == nil ? nil : $0.range }
        for r in runs.reversed() {
            let text = String(a[r].characters)
            let shown = breakable(text)
            guard shown != text else { continue }
            guard let attrs = a[r].runs.first?.attributes else { continue }
            let repl = AttributedString(shown, attributes: attrs)
            a.replaceSubrange(r, with: repl)
        }
    }
}
