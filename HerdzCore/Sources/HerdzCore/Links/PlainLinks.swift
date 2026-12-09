import Foundation

/// Links in plain text: URLs, emails and phone numbers by data detector, plus GitHub shorthand.
public enum PlainLinks {
    public struct Span: Equatable, Sendable {
        public let range: Range<String.Index>
        public let url: URL
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Empty for text longer than `TranscriptParser.previewLimit`.
    public static func spans(in text: String, repo: GitHubRepo?) -> [Span] {
        guard text.utf8.count <= TranscriptParser.previewLimit, !text.isEmpty else { return [] }
        var out: [Span] = []
        if text.contains(where: { ":@.".contains($0) }), let detector {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = m.url, let r = Range(m.range, in: text), !isFileName(text[r]) else { continue }
                out.append(Span(range: r, url: url))
            }
        }
        for m in GitHubShorthand.matches(in: text, repo: repo)
        where !out.contains(where: { $0.range.overlaps(m.range) }) {
            out.append(Span(range: m.range, url: m.url))
        }
        return out.filter { LinkRoute($0.url) != .ignore }.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// A bare file name the detector took for a web address (`main.rs`, `notes.md`: country domains): no scheme
    /// or `www.` typed, and a file name by `FileRef`'s rules.
    static func isFileName(_ s: Substring) -> Bool {
        let lower = s.lowercased()
        guard !lower.contains("://"), !lower.hasPrefix("www."), !lower.contains("@") else { return false }
        return FileRef.parse(String(s)).map { FileRef.knownExtensions.contains(($0.path as NSString).pathExtension.lowercased()) } ?? false
    }

    public static func attributed(_ text: String, repo: GitHubRepo?) -> AttributedString {
        var a = AttributedString(text)
        for s in spans(in: text, repo: repo) {
            if let r = Range(s.range, in: a) { a[r].link = s.url }
        }
        BreakableLinks.breakLinks(in: &a)
        return a
    }
}
