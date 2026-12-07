import Foundation

public enum MarkdownLinks {
    /// Rewrites file references in chat markdown to `herdie-file:` links, so a tap opens the file preview:
    /// - link destinations that are file paths: `[a](src/a.ts#L3)`
    /// - code spans whose whole text is a file path: `` `App/Chat.swift:42` `` becomes a link around the span.
    /// Fenced code blocks, spans inside link text and web links are left alone. Bare paths in prose are not linked.
    public static func rewrite(_ markdown: String) -> String {
        guard markdown.contains("`") || markdown.contains("](") else { return markdown }
        var out: [String] = []
        var fence: (char: Character, count: Int)?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let open = fence {
                if closesFence(trimmed, open) { fence = nil }
                out.append(String(line))
            } else if let opening = fenceRun(trimmed) {
                fence = opening
                out.append(String(line))
            } else {
                out.append(rewriteLine(String(line)))
            }
        }
        return out.joined(separator: "\n")
    }

    /// A fence opener: a line starting with three or more backticks or tildes, and the run that makes it.
    static func fenceRun(_ s: Substring) -> (char: Character, count: Int)? {
        guard let first = s.first, first == "`" || first == "~" else { return nil }
        let run = s.prefix { $0 == first }
        return run.count >= 3 ? (first, run.count) : nil
    }

    /// A closing fence: same character, at least as long as the opener, and nothing after the run but spaces.
    static func closesFence(_ s: Substring, _ open: (char: Character, count: Int)) -> Bool {
        guard let run = fenceRun(s), run.char == open.char, run.count >= open.count else { return false }
        return s.drop(while: { $0 == open.char }).allSatisfy { $0 == " " || $0 == "\t" }
    }

    static func rewriteLine(_ line: String) -> String {
        var out = ""
        var brackets: [Bool] = []   // one per open `[`: true when it opens image alt text (`![`)
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if c == "`" {
                let run = line[i...].prefix { $0 == "`" }
                guard let close = closingRun(of: run.count, in: line, from: run.endIndex) else {
                    out += run          // unmatched backticks are literal
                    i = run.endIndex
                    continue
                }
                let span = line[i..<close.upperBound]
                let content = line[run.endIndex..<close.lowerBound].trimmingCharacters(in: .whitespaces)
                if brackets.isEmpty, let ref = FileRef.parse(content) {
                    out += "[\(span)](\(ref.url.absoluteString))"
                } else {
                    out += span
                }
                i = close.upperBound
            } else if c == "]", line[i...].hasPrefix("]("),
                      let close = line[line.index(i, offsetBy: 2)...].firstIndex(of: ")") {
                let isImage = brackets.popLast() ?? false
                let raw = String(line[line.index(i, offsetBy: 2)..<close])
                if isImage {
                    out += "](" + raw + ")"      // image destinations are not file links
                } else {
                    var dest = raw
                    if dest.hasPrefix("<"), dest.hasSuffix(">") { dest = String(dest.dropFirst().dropLast()) }
                    let ref = FileRef.parse(dest.removingPercentEncoding ?? dest)
                    out += "](" + (ref?.url.absoluteString ?? raw) + ")"
                }
                i = line.index(after: close)
            } else {
                if c == "[" {
                    let isImage = i > line.startIndex && line[line.index(before: i)] == "!"
                    brackets.append(isImage)
                } else if c == "]" {
                    _ = brackets.popLast()
                }
                out.append(c)
                i = line.index(after: i)
            }
        }
        return out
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
