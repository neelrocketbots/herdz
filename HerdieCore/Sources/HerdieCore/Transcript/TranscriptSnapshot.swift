import Foundation

/// A reader's state for one session, saved so the chat can open instantly next time.
/// Lines `earliestLine..<nextLine` of the file are folded into `transcript` (the current session only).
public struct TranscriptSnapshot: Codable, Equatable, Sendable {
    public var sessionID: String
    public var transcriptPath: String
    public var transcript: Transcript
    /// The line each item came from (item id → line), so the snapshot can be cut at a line boundary.
    public var itemLines: [String: Int]
    public var earliestLine: Int
    public var nextLine: Int
    /// The file's line count at the last read. Fewer lines later means the file was rewritten.
    public var fileLines: Int
    public var sizer: PageSizer

    public init(sessionID: String, transcriptPath: String, transcript: Transcript, itemLines: [String: Int],
                earliestLine: Int, nextLine: Int, fileLines: Int, sizer: PageSizer) {
        self.sessionID = sessionID; self.transcriptPath = transcriptPath; self.transcript = transcript
        self.itemLines = itemLines; self.earliestLine = earliestLine; self.nextLine = nextLine
        self.fileLines = fileLines; self.sizer = sizer
    }

    /// The newest items that fit in about `maxBytes` of JSON, cut where a line starts so paging back
    /// re-reads exactly the dropped lines. Nil when not even the newest line's items fit.
    public func trimmed(toBytes maxBytes: Int) -> TranscriptSnapshot? {
        let items = transcript.items
        guard !items.isEmpty else { return nil }
        let encoder = JSONEncoder()
        var total = 0
        var cut = items.count
        for i in items.indices.reversed() {
            let size = (try? encoder.encode(items[i]).count) ?? 0
            if total + size > maxBytes { break }
            total += size
            cut = i
        }
        if cut == 0 { return self }
        guard cut < items.count, let line = itemLines[items[cut].id] else { return nil }
        // Keep every item from `line` on, including ones before `cut` that came from the same line.
        let start = items.firstIndex { (itemLines[$0.id] ?? 0) >= line } ?? cut
        var out = self
        out.transcript = transcript.suffix(from: start, keepingResults: true)
        out.itemLines = itemLines.filter { $0.value >= line }
        out.earliestLine = line
        return out
    }
}
