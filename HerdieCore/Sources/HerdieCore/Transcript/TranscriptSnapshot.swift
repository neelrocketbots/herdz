import Foundation

/// A reader's state for one session, saved so the chat can open instantly next time.
/// Lines `earliestLine..<nextLine` of the file are folded into `transcript` (the current session only).
public struct TranscriptSnapshot: Codable, Equatable, Sendable {
    /// Bumped when the saved format changes; the cache drops entries of another version.
    /// 2: user text drops `[Image #N]` markers when the message has images.
    public static let currentVersion = 2
    public var version = TranscriptSnapshot.currentVersion
    /// How many lines before a cut a tool call keeps its result (the result line follows its call closely).
    static let resultLineWindow = 2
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
    /// Size of line `nextLine - 1` with its "\n", when known: lets a restored chat poll with one read.
    /// Optional, so older cache files still decode.
    public var lastLineBytes: Int?
    /// The status strip's model and context at save time. Optional, so older saved snapshots still load.
    public var usage: ModelUsage?

    public init(sessionID: String, transcriptPath: String, transcript: Transcript, itemLines: [String: Int],
                earliestLine: Int, nextLine: Int, fileLines: Int, sizer: PageSizer,
                lastLineBytes: Int? = nil, usage: ModelUsage? = nil) {
        self.sessionID = sessionID; self.transcriptPath = transcriptPath; self.transcript = transcript
        self.itemLines = itemLines; self.earliestLine = earliestLine; self.nextLine = nextLine
        self.fileLines = fileLines; self.sizer = sizer; self.lastLineBytes = lastLineBytes
        self.usage = usage
    }

    /// The newest items that fit in about `maxBytes` of JSON, cut where a line starts so paging back
    /// re-reads exactly the dropped lines. Results kept for dropped tool calls count toward `maxBytes` too.
    /// Nil when not even the newest line's items fit.
    public func trimmed(toBytes maxBytes: Int) -> TranscriptSnapshot? {
        let items = transcript.items
        guard !items.isEmpty else { return nil }
        let encoder = JSONEncoder()
        let sizes = items.map { (try? encoder.encode($0).count) ?? 0 }
        var total = 0
        var cut = items.count
        for i in items.indices.reversed() {
            if total + sizes[i] > maxBytes { break }
            total += sizes[i]
            cut = i
        }
        while true {
            if cut == 0 { return self }
            guard cut < items.count, let line = itemLines[items[cut].id] else { return nil }
            // Keep every item from `line` on, including ones before `cut` that came from the same line.
            let start = items.firstIndex { (itemLines[$0.id] ?? 0) >= line } ?? cut
            var out = self
            // A result sits on a line just after its call: only calls near the cut can have it on a kept line.
            out.transcript = transcript.suffix(from: start) { (itemLines[$0.id] ?? 0) >= line - Self.resultLineWindow }
            out.itemLines = itemLines.filter { $0.value >= line }
            out.earliestLine = line
            let kept = sizes[start...].reduce(0, +)
            let extra = out.transcript.orphanBytes - transcript.orphanBytes
            if extra <= 0 || kept + out.transcript.orphanBytes <= maxBytes { return out }
            cut = max(cut, start) + 1     // the kept results are too big: drop one more item
        }
    }
}
