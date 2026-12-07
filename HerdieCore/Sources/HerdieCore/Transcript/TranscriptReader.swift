import Foundation

public protocol TranscriptSource: Sendable {
    /// Lines `offset...` (from 1), at most `limit`. Throws hc errors; `not_found` when the file is missing.
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult
}

public struct HCTranscriptSource: TranscriptSource {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    public func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        var params: [String: JSONValue] = ["path": .string(path), "offset": .int(Int64(offset))]
        if let limit { params["limit"] = .int(Int64(limit)) }
        return try await client.call("file.read", params, as: FileReadResult.self)
    }
}

/// Reads one terminal's Claude Code transcript incrementally.
/// `nextLine` is the first line not yet parsed; a line without "\n" is never consumed.
public actor TranscriptReader {
    public static let window = 400

    let source: any TranscriptSource
    public private(set) var session: SessionRef?
    public private(set) var transcript = Transcript()
    public private(set) var hasEarlier = false
    private var nextLine = 1        // next line to read at the tail
    private var earliestLine = 1    // first line already parsed

    public init(source: any TranscriptSource) { self.source = source }

    @discardableResult
    public func refresh(session newSession: SessionRef) async throws -> Transcript {
        if session?.transcriptPath != newSession.transcriptPath {
            if session != nil { transcript.startNewSession(id: newSession.sessionID) }
            session = newSession
            nextLine = 0      // 0 = "not opened yet": read the last window
        } else {
            session = newSession
        }
        try await readTail()
        return transcript
    }

    @discardableResult
    public func loadEarlier() async throws -> Transcript {
        guard let path = session?.transcriptPath, earliestLine > 1 else { hasEarlier = false; return transcript }
        let start = max(1, earliestLine - Self.window)
        let result = try await source.read(path: path, offset: start, limit: earliestLine - start)
        transcript.prepend(Self.records(in: result.text, keepPartialLast: true).records)
        earliestLine = start
        hasEarlier = start > 1
        return transcript
    }

    private func readTail() async throws {
        guard let path = session?.transcriptPath else { return }
        do {
            if nextLine == 0 {
                let probe = try await source.read(path: path, offset: 1, limit: 0)
                nextLine = max(1, probe.lines - Self.window + 1)
                earliestLine = nextLine
                hasEarlier = nextLine > 1
            }
            var result = try await source.read(path: path, offset: nextLine, limit: nil)
            if result.lines < nextLine - 1 {
                // The file shrank (rewritten): start again from its last window.
                nextLine = max(1, result.lines - Self.window + 1)
                earliestLine = nextLine
                hasEarlier = nextLine > 1
                result = try await source.read(path: path, offset: nextLine, limit: nil)
            }
            let parsed = Self.records(in: result.text, keepPartialLast: false)
            transcript.append(parsed.records)
            nextLine += parsed.completeLines
        } catch let error as HCError where error.kind == "not_found" {
            return
        }
    }

    /// Parses complete lines. The last line counts only if it ends in "\n" (unless `keepPartialLast`).
    static func records(in text: String, keepPartialLast: Bool) -> (records: [TranscriptRecord], completeLines: Int) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() } else if !keepPartialLast, !lines.isEmpty { lines.removeLast() }
        return (lines.flatMap { TranscriptParser.parse(line: String($0)) }, lines.count)
    }
}
