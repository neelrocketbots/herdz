import Foundation

/// The last lines of a growing output file, kept up to date by reading only from the last line already shown
/// (it may still be growing, as a progress line does) to the end.
public struct OutputTail: Equatable, Sendable {
    /// The file's line count when `text` was read (`file.read`'s `lines`, counting a last line without "\n").
    public var lines: Int
    public var text: String
    public init(lines: Int, text: String) { self.lines = lines; self.text = text }

    /// Where the next read starts, given the file now has `count` lines: nil when it must be read afresh
    /// (nothing shown yet, or the file shrank).
    public func resumeLine(count: Int) -> Int? {
        guard lines > 0, count >= lines else { return nil }
        return lines
    }

    /// `chunk` (lines `resumeLine...` of a file now `count` lines long) in place of the last line shown, keeping
    /// at most `keep` lines.
    public func merged(chunk: String, count: Int, keep: Int) -> OutputTail {
        var shown = Self.split(text)
        if !shown.isEmpty { shown.removeLast() }
        shown += Self.split(chunk)
        return OutputTail(lines: count, text: shown.suffix(keep).joined())
    }

    /// Lines with their "\n" kept; a last line without one stays as it is.
    static func split(_ s: String) -> [Substring] {
        var out: [Substring] = []
        var start = s.startIndex
        while let nl = s[start...].firstIndex(of: "\n") {
            let next = s.index(after: nl)
            out.append(s[start..<next])
            start = next
        }
        if start < s.endIndex { out.append(s[start...]) }
        return out
    }
}
