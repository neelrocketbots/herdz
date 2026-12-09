import Foundation

/// Picks how many transcript lines to ask for so a page is about `targetBytes`.
/// hc's `file.read` has no byte limit, so this learns bytes per line from what earlier reads returned.
public struct PageSizer: Codable, Equatable, Sendable {
    public static let targetBytes = 256 * 1024
    public static let lineRange = 5...200
    /// Before anything has been read.
    public static let fallbackLines = 50

    public private(set) var bytes = 0
    public private(set) var lines = 0

    public init() {}

    /// Records `lines` complete lines that took `bytes` bytes.
    public mutating func observe(bytes: Int, lines: Int) {
        guard bytes > 0, lines > 0 else { return }
        self.bytes += bytes
        self.lines += lines
    }

    /// Average bytes per line so far; nil before any observation.
    public var bytesPerLine: Int? { lines > 0 ? max(1, bytes / lines) : nil }

    /// Lines for the next page: about `targetBytes`, within `lineRange`.
    public var pageLines: Int {
        guard let perLine = bytesPerLine else { return Self.fallbackLines }
        return min(max(Self.targetBytes / perLine, Self.lineRange.lowerBound), Self.lineRange.upperBound)
    }

    /// Estimated size of `lines` lines; nil before any observation.
    public func estimatedBytes(lines: Int) -> Int? { bytesPerLine.map { $0 * lines } }
}
