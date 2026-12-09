import Foundation

/// Tap an inline code span to copy it. Markdown renders a span as a text run, which can't be tapped, but a link can.
/// So each span becomes a link to a private `herdie-copy:` URL that carries the code, and the app copies instead of
/// opening. Spans inside link destinations, fenced and indented code blocks are left as they are. Code in the text
/// of a real link is unwrapped to plain text: a code span in a link can't keep the link's tint, and the link must.
/// A span that crosses a line break is left alone, like the other chat rewrites here.
public enum InlineCodeCopy {
    public static let scheme = "herdie-copy"

    /// `herdie-copy:` plus the code, percent-encoded so it is safe inside `( )`.
    public static func url(for code: String) -> URL {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let enc = code.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return URL(string: "\(scheme):\(enc)")!
    }

    /// The code a copy link carries, or nil for any other URL.
    public static func code(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        return String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding
    }

    public static func rewrite(_ markdown: String) -> String {
        guard markdown.contains("`") else { return markdown }
        var out: [String] = []
        var fence: (char: Character, count: Int)?
        var prevBlank = true, prevIndentedCode = false, inList = false
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            // The line without its container: block quote markers, list markers, any indent.
            let inner = unwrapped(line)
            let quoted = trimmed.hasPrefix(">")
            let blank = trimmed.allSatisfy { $0 == "\t" || $0 == "\r" }
            if let open = fence {
                if MarkdownLinks.closesFence(inner, open) { fence = nil }
                out.append(String(line))
                continue
            }
            let indented = line.hasPrefix("    ") || line.hasPrefix("\t")
            if indented, !blank, (prevBlank || prevIndentedCode), !inList {
                prevIndentedCode = true; prevBlank = false
                out.append(String(line))
                continue
            }
            prevIndentedCode = false
            prevBlank = blank
            if blank { out.append(String(line)); continue }
            if !indented { inList = isListMarker(trimmed) }
            // A backtick fence's info string can't hold a backtick: ```x``` is inline code.
            if let opening = MarkdownLinks.fenceRun(inner), !indented || inList || quoted,
               !(opening.char == "`" && inner.dropFirst(opening.count).contains("`")) {
                fence = opening
                out.append(String(line))
            } else {
                out.append(rewriteLine(String(line)))
            }
        }
        return out.joined(separator: "\n")
    }

    /// `line` without leading blanks, `>` markers and list markers, so a fence is found wherever it is nested.
    private static func unwrapped(_ line: Substring) -> Substring {
        var s = line.drop(while: { $0 == " " || $0 == "\t" })
        while true {
            if s.first == ">" {
                s = s.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
            } else if isListMarker(s) {
                let marker = s.prefix { $0 != " " }
                s = s.dropFirst(marker.count).drop(while: { $0 == " " || $0 == "\t" })
            } else {
                return s
            }
        }
    }

    private static func isListMarker(_ s: Substring) -> Bool {
        guard let first = s.first else { return false }
        if "-*+".contains(first) { return s.dropFirst().first == " " }
        let digits = s.prefix { $0.isNumber }
        guard (1...9).contains(digits.count) else { return false }
        let rest = s.dropFirst(digits.count)
        return (rest.first == "." || rest.first == ")") && rest.dropFirst().first == " "
    }

    static func rewriteLine(_ line: String) -> String {
        var edits: [(range: Range<String.Index>, copy: String, plain: String)] = []
        var opens: [(edits: Int, image: Bool)] = []   // open `[`: how many edits existed then, and whether it opens image alt text
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if c == "\\" {
                // An escaped character is literal: `\`` is not a code span.
                i = line.index(after: i)
                if i < line.endIndex { i = line.index(after: i) }
            } else if c == "`" {
                let run = line[i...].prefix { $0 == "`" }
                guard let close = closingRun(of: run.count, in: line, from: run.endIndex) else {
                    i = run.endIndex
                    continue
                }
                var content = String(line[run.endIndex..<close.lowerBound])
                // CommonMark: one space is stripped from both ends when both have one and it isn't all spaces.
                if content.count >= 2, content.first == " ", content.last == " ", content.contains(where: { $0 != " " }) {
                    content = String(content.dropFirst().dropLast())
                }
                if !content.allSatisfy({ $0 == " " || $0 == "\t" }) {
                    let span = line[i..<close.upperBound]
                    edits.append((i..<close.upperBound, "[\(span)](\(url(for: content).absoluteString))", escape(content)))
                }
                i = close.upperBound
            } else if c == "[" {
                opens.append((edits.count, i > line.startIndex && line[line.index(before: i)] == "!"))
                i = line.index(after: i)
            } else if c == "]" {
                let open = opens.popLast()
                let next = line.index(after: i)
                if line[next...].hasPrefix("("), let end = destinationEnd(in: line, from: line.index(after: next)) {
                    // Spans in link text are not copy targets. In a link they become plain text; in image alt they stay.
                    if let open {
                        if open.image {
                            edits.removeSubrange(open.edits...)
                        } else {
                            for k in open.edits..<edits.count { edits[k].copy = edits[k].plain }
                        }
                    }
                    i = end
                } else {
                    i = next
                }
            } else {
                i = line.index(after: i)
            }
        }
        guard !edits.isEmpty else { return line }
        var s = line
        for e in edits.reversed() { s.replaceSubrange(e.range, with: e.copy) }
        return s
    }

    /// Code as link text: markdown punctuation escaped, so it reads the same.
    private static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            if "\\`*_[]<>!~&|#".contains(c) { out.append("\\") }
            out.append(c)
        }
        return out
    }

    /// The index after the `)` that ends a link destination starting at `from`, or nil.
    private static func destinationEnd(in line: String, from: String.Index) -> String.Index? {
        var j = from
        if line[j...].hasPrefix("<"), let gt = line[j...].firstIndex(of: ">") { j = gt }
        guard let close = line[j...].firstIndex(of: ")") else { return nil }
        return line.index(after: close)
    }

    /// The next run of exactly `count` backticks at or after `from`.
    private static func closingRun(of count: Int, in line: String, from: String.Index) -> Range<String.Index>? {
        var j = from
        while j < line.endIndex {
            if line[j] == "`" {
                let run = line[j...].prefix { $0 == "`" }
                if run.count == count { return j..<run.endIndex }
                j = run.endIndex
            } else {
                j = line.index(after: j)
            }
        }
        return nil
    }
}
