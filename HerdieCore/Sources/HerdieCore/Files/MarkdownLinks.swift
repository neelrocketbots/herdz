import Foundation

public enum MarkdownLinks {
    /// Rewrites file references in chat markdown to `herdie-file:` links, so a tap opens the file preview:
    /// - link destinations that are file paths: `[a](src/a.ts#L3)`
    /// - code spans whose whole text is a file path: `` `App/Chat.swift:42` `` becomes a link around the span.
    /// Fenced code blocks, spans inside link text and web links are left alone. Bare paths in prose are not linked.
    public static func rewrite(_ markdown: String) -> String {
        guard markdown.contains("`") || markdown.contains("](") else { return markdown }
        var out: [String] = []
        var fence: String?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                out.append(String(line))
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                out.append(String(line))
            } else {
                out.append(rewriteLine(String(line)))
            }
        }
        return out.joined(separator: "\n")
    }

    static func rewriteLine(_ line: String) -> String {
        var out = ""
        var depth = 0          // inside [link text]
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
                if depth == 0, let ref = FileRef.parse(content) {
                    out += "[\(span)](\(ref.url.absoluteString))"
                } else {
                    out += span
                }
                i = close.upperBound
            } else if c == "]", line[i...].hasPrefix("]("),
                      let close = line[line.index(i, offsetBy: 2)...].firstIndex(of: ")") {
                depth = max(0, depth - 1)
                var dest = String(line[line.index(i, offsetBy: 2)..<close])
                if dest.hasPrefix("<"), dest.hasSuffix(">") { dest = String(dest.dropFirst().dropLast()) }
                let ref = FileRef.parse(dest.removingPercentEncoding ?? dest)
                out += "](" + (ref?.url.absoluteString ?? String(line[line.index(i, offsetBy: 2)..<close])) + ")"
                i = line.index(after: close)
            } else {
                if c == "[" { depth += 1 } else if c == "]" { depth = max(0, depth - 1) }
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
