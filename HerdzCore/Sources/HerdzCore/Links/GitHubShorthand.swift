import Foundation

/// `#123`, `owner/repo#123` and commit SHAs as GitHub links.
public enum GitHubShorthand {
    public struct Match: Equatable, Sendable {
        public let range: Range<String.Index>
        public let url: URL
    }

    // Spans that are never touched: inline code, whole markdown links, autolinks, bare URLs.
    private static let protected = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`).+?(?<!`)\1(?!`)|\[[^\]]*\]\([^)]*\)|<[^>\s]+>|\b[a-zA-Z][a-zA-Z0-9+.-]*://\S+"#)
    private static let qualified = try! NSRegularExpression(pattern: #"(?<![\w/.\-#])([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]*[A-Za-z0-9_-])#(\d+)(?![\w])"#)
    private static let issue = try! NSRegularExpression(pattern: #"(?<![\w#/&.\-])#(\d+)(?![\w])"#)
    private static let sha = try! NSRegularExpression(pattern: #"(?<![\w/#.\-])[0-9a-f]{7,40}(?![\w\-/]|\.\w)"#)

    /// Matches in one line of text (no fence handling). `repo` is the chat's origin; without it only `owner/repo#123` links.
    public static func matches(in text: String, repo: GitHubRepo?) -> [Match] {
        guard text.contains("#") || repo != nil else { return [] }
        let ns = NSRange(text.startIndex..., in: text)
        let blocked = protected.matches(in: text, range: ns).map(\.range)
        var taken = blocked
        var out: [Match] = []
        func free(_ r: NSRange) -> Bool { !taken.contains { NSIntersectionRange($0, r).length > 0 } }
        func add(_ r: NSRange, _ url: URL?) {
            guard let url, let range = Range(r, in: text), free(r) else { return }
            taken.append(r); out.append(Match(range: range, url: url))
        }
        for m in qualified.matches(in: text, range: ns) {
            let owner = (text as NSString).substring(with: m.range(at: 1))
            let name = (text as NSString).substring(with: m.range(at: 2))
            add(m.range, GitHubRepo(owner: owner, name: name).issueURL((text as NSString).substring(with: m.range(at: 3))))
        }
        if let repo {
            for m in issue.matches(in: text, range: ns) {
                add(m.range, repo.issueURL((text as NSString).substring(with: m.range(at: 1))))
            }
            for m in sha.matches(in: text, range: ns) {
                let s = (text as NSString).substring(with: m.range)
                guard s.contains(where: \.isNumber), s.contains(where: { "abcdef".contains($0) }) else { continue }
                add(m.range, repo.commitURL(s))
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Markdown with shorthand turned into links. Fenced code blocks are left alone, as are code spans and existing links.
    public static func rewrite(_ markdown: String, repo: GitHubRepo?) -> String {
        guard markdown.contains("#") || repo != nil else { return markdown }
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
                out.append(rewriteLine(String(line), repo: repo))
            }
        }
        return out.joined(separator: "\n")
    }

    static func rewriteLine(_ line: String, repo: GitHubRepo?) -> String {
        var s = line
        for m in matches(in: line, repo: repo).reversed() {
            s.replaceSubrange(m.range, with: "[\(line[m.range])](\(m.url.absoluteString))")
        }
        return s
    }
}
