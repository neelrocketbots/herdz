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

    // Operations suspend at `await source.read`; this FIFO lock keeps them from interleaving.
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(source: any TranscriptSource) { self.source = source }

    private func acquire() async {
        if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    @discardableResult
    public func refresh(session newSession: SessionRef) async throws -> Transcript {
        await acquire()
        defer { release() }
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
        await acquire()
        defer { release() }
        guard let path = session?.transcriptPath, earliestLine > 1 else { hasEarlier = false; return transcript }
        // Pages end exactly at `earliestLine`. When the host truncates a page (size cap), retry with a
        // smaller page so no lines go missing between the page and what is already loaded.
        var count = min(Self.window, earliestLine - 1)
        while true {
            let start = earliestLine - count
            let result = try await source.read(path: path, offset: start, limit: count)
            let parsed = Self.records(in: result.text, keepPartialLast: false)
            if parsed.completeLines >= count || count == 1 {
                // A single oversized line (count == 1) is skipped.
                transcript.prepend(parsed.records)
                earliestLine = start
                break
            }
            count = max(1, count / 2)
        }
        hasEarlier = earliestLine > 1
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
            var result: FileReadResult
            do {
                result = try await source.read(path: path, offset: nextLine, limit: nil)
            } catch let error as HCError where error.kind == "invalid_params" {
                // hc rejects an offset past the end ("offset N: the file has M lines"), including the
                // caught-up offset lines + 1. Probe the line count (offset 1 is always valid) to tell apart.
                let count = try await source.read(path: path, offset: 1, limit: 0).lines
                if count == nextLine - 1 { return }     // nothing new
                guard count < nextLine - 1 else { throw error }
                result = try await restartAtLastWindow(path: path, lines: count)
            }
            if result.lines < nextLine - 1 {
                result = try await restartAtLastWindow(path: path, lines: result.lines)
            }
            let parsed = Self.records(in: result.text, keepPartialLast: false)
            transcript.append(parsed.records)
            nextLine += parsed.completeLines
            // Cut-off line (host size cap) that is complete because a later line exists: skip it.
            // A short last line still being written has no later line, so it is read again.
            if parsed.completeLines == 0, !result.text.isEmpty, result.last >= nextLine, result.lines > nextLine {
                nextLine += 1
            }
        } catch let error as HCError where error.kind == "not_found" {
            return
        }
    }

    /// The file shrank (rewritten): start again from its last window.
    private func restartAtLastWindow(path: String, lines: Int) async throws -> FileReadResult {
        nextLine = max(1, lines - Self.window + 1)
        earliestLine = nextLine
        hasEarlier = nextLine > 1
        return try await source.read(path: path, offset: nextLine, limit: nil)
    }

    /// Parses complete lines. The last line counts only if it ends in "\n" (unless `keepPartialLast`).
    static func records(in text: String, keepPartialLast: Bool) -> (records: [TranscriptRecord], completeLines: Int) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() } else if !keepPartialLast, !lines.isEmpty { lines.removeLast() }
        return (lines.flatMap { TranscriptParser.parse(line: String($0)) }, lines.count)
    }
}
