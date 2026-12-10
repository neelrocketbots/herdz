import Foundation

public protocol TranscriptSource: Sendable {
    /// Lines `offset...` (from 1), at most `limit`. Throws hc errors; `not_found` when the file is missing.
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult
    /// The same, for a read expected to be big (a first open, a catch-up, an earlier page): a source may
    /// compress it. Defaults to `read`.
    func readLarge(path: String, offset: Int, limit: Int?) async throws -> FileReadResult
}

extension TranscriptSource {
    public func readLarge(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        try await read(path: path, offset: offset, limit: limit)
    }
}

public struct HCTranscriptSource: TranscriptSource {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    public func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        var params: [String: JSONValue] = ["path": .string(path), "offset": .int(Int64(offset))]
        if let limit { params["limit"] = .int(Int64(limit)) }
        do {
            return try await client.call("file.read", params, as: FileReadResult.self)
        } catch where LargeFileReader.handles(error) {
            // Over hc's 64 MB file or 8 MB line limit (a long session with pasted images): read it with awk.
            return try await LargeFileReader(runner: HCCommandRunner(client: client)).read(path: path, offset: offset, limit: limit)
        }
    }

    /// Gzipped through `machine.exec` (`LargeFileReader`, compressed): about 3-4x fewer bytes than `file.read`'s
    /// JSON-escaped text, after base64. hc's answers pass through (not found, an offset past the end); anything
    /// else (no gzip, a failed exec) falls back to `read`.
    public func readLarge(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        do {
            return try await LargeFileReader(runner: HCCommandRunner(client: client), compressed: true)
                .read(path: path, offset: offset, limit: limit)
        } catch let error as HCError where error.kind == "not_found" || error.kind == "invalid_params" {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return try await read(path: path, offset: offset, limit: limit)
        }
    }
}

/// Reads one terminal's Claude Code transcript incrementally.
/// `nextLine` is the first line not yet parsed; a line without "\n" is never consumed.
/// First open reads only the last `initialWindow` lines; `loadEarlier` then pages back in pages of about
/// `PageSizer.targetBytes`. A cached snapshot (`restore`) lets a reopened chat show at once.
public actor TranscriptReader {
    /// Lines to have loaded after a first open plus backfill (`needsBackfill`).
    public static let window = 400
    /// Lines in the first read of a newly opened file: small, so the newest messages show quickly.
    public static let initialWindow = 30
    /// A restored snapshot further behind the file than this (estimated) is dropped: opening afresh is faster.
    public static let catchUpBytes = 1024 * 1024
    /// A tail read starts one line early (at the last line already read, which hc always accepts) when that
    /// line is at most this big. Then a poll with nothing new costs one `file.read` instead of a rejected
    /// read plus a line-count probe. A bigger last line is not worth re-reading on every poll: most lines are
    /// under 2 KB, but a big tool result (often 50 KB and more) would otherwise go again every 1.5 s.
    public static let anchorBytes = 4 * 1024

    let source: any TranscriptSource
    /// Keep `isSidechain` records: true for a subagent's own transcript file.
    let includeSidechain: Bool
    /// Model and context from the newest assistant record read so far; nil until one is seen.
    public private(set) var usage: ModelUsage?
    public private(set) var session: SessionRef?
    public private(set) var transcript = Transcript()
    public private(set) var hasEarlier = false
    private var nextLine = 1        // next line to read at the tail
    private var earliestLine = 1    // first line already parsed
    private var fileLines = 0       // the file's line count at the last read
    private var sizer = PageSizer()
    /// The line each current-session item came from, for snapshots.
    private var itemLines: [String: Int] = [:]
    /// False after a rewrite restart: older items may not match the new file's lines.
    private var cacheable = true
    /// Set by `restore` until the first refresh checks the file against the snapshot.
    private var restoredLines: Int?
    /// Size of line `nextLine - 1` (with its "\n") when the last tail read ended on it; nil when unknown.
    private var lastLineBytes: Int?
    /// The next tail read catches up a restored snapshot (up to `catchUpBytes` behind): read it compressed.
    private var restoredCatchUp = false

    // Operations suspend at `await source.read`; this FIFO lock keeps them from interleaving.
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(source: any TranscriptSource, includeSidechain: Bool = false) {
        self.source = source
        self.includeSidechain = includeSidechain
    }

    private func acquire() async {
        if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    /// True while a first open has fewer than `window` lines and there are earlier ones to page in.
    /// False while a restored snapshot waits for its first refresh: paging then would race the snapshot check.
    public var needsBackfill: Bool { hasEarlier && restoredLines == nil && nextLine - earliestLine < Self.window }

    /// Lines the next `loadEarlier` page asks for.
    public var pageLines: Int { sizer.pageLines }

    /// Before the first refresh: start from a cached snapshot of `session`, so its items show at once.
    /// The next refresh reads only lines after the snapshot, or opens afresh if the file shrank or ran far ahead.
    /// Returns nil (and changes nothing) if the reader already opened something or the snapshot is for another file.
    @discardableResult
    public func restore(_ snapshot: TranscriptSnapshot, session newSession: SessionRef) async -> Transcript? {
        await acquire()
        defer { release() }
        guard session == nil, snapshot.sessionID == newSession.sessionID, snapshot.transcriptPath == newSession.transcriptPath,
              snapshot.earliestLine >= 1, snapshot.earliestLine <= snapshot.nextLine else { return nil }
        session = newSession
        transcript = snapshot.transcript
        itemLines = snapshot.itemLines
        earliestLine = snapshot.earliestLine
        nextLine = snapshot.nextLine
        fileLines = snapshot.fileLines
        sizer = snapshot.sizer
        usage = snapshot.usage
        hasEarlier = earliestLine > 1
        restoredLines = snapshot.fileLines
        lastLineBytes = snapshot.lastLineBytes
        return transcript
    }

    /// The current session's state for `TranscriptCache`; nil before anything was read or after a rewrite restart.
    public func snapshot() async -> TranscriptSnapshot? {
        await acquire()
        defer { release() }
        guard let session, nextLine > 0, cacheable, restoredLines == nil else { return nil }
        let current = transcript.suffix(from: transcript.currentSessionStart, keepingResults: false)
        guard !current.items.isEmpty, current.items.allSatisfy({ itemLines[$0.id] != nil }) else { return nil }
        return TranscriptSnapshot(sessionID: session.sessionID, transcriptPath: session.transcriptPath, transcript: current,
                                  itemLines: itemLines, earliestLine: earliestLine, nextLine: nextLine,
                                  fileLines: fileLines, sizer: sizer,
                                  lastLineBytes: lastLineBytes, usage: usage)
    }

    @discardableResult
    public func refresh(session newSession: SessionRef) async throws -> Transcript {
        await acquire()
        defer { release() }
        if session?.transcriptPath != newSession.transcriptPath {
            if session != nil { transcript.startNewSession(id: newSession.sessionID) }
            session = newSession
            nextLine = 0      // 0 = "not opened yet": read the last window
            itemLines = [:]
            usage = nil
            cacheable = true
            restoredLines = nil
            lastLineBytes = nil
        } else {
            session = newSession
        }
        try await readTail()
        return transcript
    }

    /// Keeps about the newest `maxItems` items, cut where a line starts so `loadEarlier` reads exactly the
    /// dropped lines back. Items of earlier sessions go too. For a chat that left the screen: on screen, the
    /// user may be reading old pages. No-op when the items' lines aren't known (just restored or rewritten).
    /// Like a snapshot, only calls just before the cut keep their result (it may sit on a kept line).
    /// When the current session itself needs no cut, the earlier sessions' items still go.
    /// `allowed` is asked once the reader is free, just before the cut: false skips it (the chat came back on screen).
    public func trim(toItems maxItems: Int, if allowed: @Sendable () async -> Bool = { true }) async {
        await acquire()
        defer { release() }
        guard await allowed() else { return }
        let items = transcript.items
        guard items.count > maxItems else { return }
        let sessionStart = transcript.currentSessionStart
        let from = max(items.count - maxItems, sessionStart)
        guard restoredLines == nil, let line = items[from...].lazy.compactMap({ self.itemLines[$0.id] }).first,
              line > earliestLine else {
            // Earlier sessions are never paged back in, and own no lines: `earliestLine` and `hasEarlier` stand.
            if sessionStart > 0 { transcript = transcript.suffix(from: sessionStart, keepingResults: false) }
            return
        }
        let start = items.firstIndex { (itemLines[$0.id] ?? 0) >= line } ?? from
        let lines = itemLines
        transcript = transcript.suffix(from: start) { (lines[$0.id] ?? 0) >= line - TranscriptSnapshot.resultLineWindow }
        itemLines = itemLines.filter { $0.value >= line }
        earliestLine = line
        hasEarlier = true
    }

    /// One page before what is loaded, sized by `PageSizer` (about 256 KB).
    @discardableResult
    public func loadEarlier() async throws -> Transcript {
        try await loadEarlierPage().transcript
    }

    /// Like `loadEarlier`, also returning the ids of the items this page inserted (not tail items a refresh added).
    public func loadEarlierPage() async throws -> (transcript: Transcript, inserted: Set<String>) {
        await acquire()
        defer { release() }
        guard restoredLines == nil else { return (transcript, []) }   // the next refresh decides whether the snapshot stands
        guard let path = session?.transcriptPath, earliestLine > 1 else { hasEarlier = false; return (transcript, []) }
        let before = Set(transcript.items.map(\.id))
        // Pages end exactly at `earliestLine`. When the host truncates a page (size cap), retry with a
        // smaller page so no lines go missing between the page and what is already loaded.
        var count = min(sizer.pageLines, earliestLine - 1)
        while true {
            let start = earliestLine - count
            let result = try await source.readLarge(path: path, offset: start, limit: count)
            fileLines = result.lines
            let parsed = Self.records(in: result.text, keepPartialLast: false, includeSidechain: includeSidechain)
            if parsed.completeLines >= count || count == 1 {
                if usage == nil { usage = ModelUsage.latest(in: result.text) }
                // A single oversized line (count == 1) is skipped.
                sizer.observe(bytes: result.text.utf8.count, lines: parsed.completeLines)
                noteLines(parsed.lines, from: start)
                transcript.prepend(parsed.lines.flatMap { $0 })
                earliestLine = start
                break
            }
            count = max(1, count / 2)
        }
        hasEarlier = earliestLine > 1
        return (transcript, Set(transcript.items.map(\.id)).subtracting(before))
    }

    private func readTail() async throws {
        guard let path = session?.transcriptPath else { return }
        do {
            if let cachedLines = restoredLines {
                restoredLines = nil
                let count = try await source.read(path: path, offset: 1, limit: 0).lines
                let behind = count - (nextLine - 1)
                let tooFar = sizer.estimatedBytes(lines: behind).map { $0 > Self.catchUpBytes } ?? (behind > Self.window)
                if count < cachedLines || behind < 0 || tooFar {
                    // Rewritten, or so far ahead that catching up is slower than opening afresh: drop the snapshot.
                    transcript = Transcript()
                    itemLines = [:]
                    usage = nil
                    nextLine = 0
                } else if behind == 0 {
                    fileLines = count
                    return
                } else {
                    restoredCatchUp = true
                }
            }
            // A first open, or a catch-up after a restored snapshot: possibly big, so compressed.
            let large = nextLine == 0 || restoredCatchUp
            restoredCatchUp = false
            if nextLine == 0 {
                let probe = try await source.read(path: path, offset: 1, limit: 0)
                nextLine = max(1, probe.lines - Self.initialWindow + 1)
                earliestLine = nextLine
                hasEarlier = nextLine > 1
            }
            var result: FileReadResult
            do {
                if nextLine > 1, let bytes = lastLineBytes, bytes <= Self.anchorBytes {
                    let anchored = try await source.read(path: path, offset: nextLine - 1, limit: nil)
                    // Only the anchor came back although later lines exist: the next line is over the
                    // host's size cap. Read from it directly so the cut-off rule below can skip it.
                    if Self.firstLineBytes(in: anchored.text) != bytes {
                        // The anchor changed size or isn't complete: the file was rewritten.
                        result = try await restartAtLastWindow(path: path, lines: anchored.lines)
                    } else if let rest = Self.droppingFirstLine(anchored) {
                        result = rest
                    } else {
                        result = try await source.read(path: path, offset: nextLine, limit: nil)
                    }
                } else if large {
                    result = try await source.readLarge(path: path, offset: nextLine, limit: nil)
                } else {
                    result = try await source.read(path: path, offset: nextLine, limit: nil)
                }
            } catch let error as HCError where error.kind == "invalid_params" {
                // hc rejects an offset past the end ("offset N: the file has M lines"), including the
                // caught-up offset lines + 1. Probe the line count (offset 1 is always valid) to tell apart.
                let count = try await source.read(path: path, offset: 1, limit: 0).lines
                if count == nextLine - 1 { fileLines = count; return }     // nothing new
                guard count < nextLine - 1 else { throw error }
                result = try await restartAtLastWindow(path: path, lines: count)
            }
            if result.lines < nextLine - 1 {
                result = try await restartAtLastWindow(path: path, lines: result.lines)
            }
            fileLines = result.lines
            let parsed = Self.records(in: result.text, keepPartialLast: false, includeSidechain: includeSidechain)
            if let latest = ModelUsage.latest(in: result.text) { usage = latest }
            sizer.observe(bytes: result.text.utf8.count, lines: parsed.completeLines)
            noteLines(parsed.lines, from: nextLine)
            transcript.append(parsed.lines.flatMap { $0 })
            nextLine += parsed.completeLines
            if parsed.completeLines > 0 { lastLineBytes = Self.lastCompleteLineBytes(in: result.text) }
            // Cut-off line (host size cap) that is complete because a later line exists: skip it.
            // A short last line still being written has no later line, so it is read again.
            if parsed.completeLines == 0, !result.text.isEmpty, result.last >= nextLine, result.lines > nextLine {
                nextLine += 1
                lastLineBytes = nil      // the skipped line is huge: never anchor on it
            }
        } catch let error as HCError where error.kind == "not_found" {
            return
        }
    }

    /// The file shrank (rewritten): start again from its last window.
    private func restartAtLastWindow(path: String, lines: Int) async throws -> FileReadResult {
        lastLineBytes = nil
        nextLine = max(1, lines - Self.initialWindow + 1)
        earliestLine = nextLine
        hasEarlier = nextLine > 1
        itemLines = [:]
        usage = nil
        cacheable = false     // items from before the rewrite have no lines in the new file
        return try await source.readLarge(path: path, offset: nextLine, limit: nil)
    }

    /// Remembers the line of each item-making record (the first sighting wins).
    private func noteLines(_ lines: [[TranscriptRecord]], from start: Int) {
        for (i, records) in lines.enumerated() {
            for record in records {
                if let id = record.itemID, itemLines[id] == nil { itemLines[id] = start + i }
            }
        }
    }

    /// A read that started one line early, without that line. Nil when the first line isn't complete in
    /// `result`, or when nothing but that line came back although the file has more.
    static func droppingFirstLine(_ result: FileReadResult) -> FileReadResult? {
        let utf8 = result.text.utf8
        guard result.last >= result.first, let newline = utf8.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        if result.last == result.first, result.lines > result.first { return nil }
        let rest = String(decoding: utf8[utf8.index(after: newline)...], as: UTF8.self)
        return FileReadResult(first: result.first + 1, last: result.last, lines: result.lines, text: rest)
    }

    /// Byte size of the first line of `text` including its "\n"; nil if it has none.
    static func firstLineBytes(in text: String) -> Int? {
        let utf8 = text.utf8
        guard let end = utf8.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        return utf8.distance(from: utf8.startIndex, to: end) + 1
    }

    /// Byte size of the last line in `text` that ends in "\n" (including it); nil if none does.
    static func lastCompleteLineBytes(in text: String) -> Int? {
        let utf8 = text.utf8
        guard let end = utf8.lastIndex(of: UInt8(ascii: "\n")) else { return nil }
        let start = utf8[..<end].lastIndex(of: UInt8(ascii: "\n")).map { utf8.index(after: $0) } ?? utf8.startIndex
        return utf8.distance(from: start, to: end) + 1
    }

    /// Parses complete lines, one record list per line. The last line counts only if it ends in "\n"
    /// (unless `keepPartialLast`).
    static func records(in text: String, keepPartialLast: Bool, includeSidechain: Bool = false) -> (lines: [[TranscriptRecord]], completeLines: Int) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() } else if !keepPartialLast, !lines.isEmpty { lines.removeLast() }
        return (lines.map { TranscriptParser.parse(line: String($0), includeSidechain: includeSidechain) }, lines.count)
    }
}
