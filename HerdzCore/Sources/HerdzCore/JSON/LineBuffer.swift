/// Collects bytes and hands back each complete `\n`-terminated line, decoded as UTF-8.
/// Partial lines (including split multibyte characters) wait for the next chunk.
/// Linear in the bytes appended: each chunk scans only its new bytes, and the consumed lines are dropped once.
public struct LineBuffer: Sendable {
    private var pending: [UInt8] = []
    /// `pending[..<scanned]` holds no newline: the next scan starts here.
    private(set) var scanned = 0

    public init() {}

    public mutating func append(_ bytes: some Sequence<UInt8>) -> [String] {
        pending.append(contentsOf: bytes)
        var lines: [String] = []
        var start = 0
        while let newline = pending[scanned...].firstIndex(of: 0x0A) {
            var end = newline
            if end > start, pending[end - 1] == 0x0D { end -= 1 }
            if end > start { lines.append(String(decoding: pending[start..<end], as: UTF8.self)) }
            start = newline + 1
            scanned = start
        }
        if start > 0 { pending.removeSubrange(..<start) }
        scanned = pending.count
        return lines
    }
}
