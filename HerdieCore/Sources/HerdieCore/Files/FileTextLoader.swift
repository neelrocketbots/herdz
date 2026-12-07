import Foundation

/// A loaded run of a text file's lines.
public struct TextWindow: Equatable, Sendable {
    /// Line number of `lines[0]`, from 1.
    public var firstLine: Int
    /// Lines without their line ends.
    public var lines: [String]
    /// The file's line count when last read.
    public var totalLines: Int

    public init(firstLine: Int, lines: [String], totalLines: Int) {
        self.firstLine = firstLine; self.lines = lines; self.totalLines = totalLines
    }

    public var lastLine: Int { firstLine + lines.count - 1 }
    public var hasEarlier: Bool { firstLine > 1 }
    public var hasMore: Bool { lastLine < totalLines }
    public func contains(line: Int) -> Bool { line >= firstLine && line <= lastLine }
}

/// Pages a text file through `file.read` for the preview: 2,000 lines at a time, more on scroll,
/// earlier pages above a jump, and jumps to a line. Public operations are serialized by a FIFO
/// lock, so a `loadMore` racing an `open(at:)` always works on the window the other one left.
public actor FileTextLoader {
    public static let pageSize = 2_000
    /// Lines shown above a jumped-to line.
    public static let context = 100
    /// Stands in for a line too big for one `file.read` (8 MB cap).
    public static let oversizedLine = "… (line too long to show)"

    let source: any TranscriptSource
    public let path: String
    public private(set) var window: TextWindow?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(source: any TranscriptSource, path: String) {
        self.source = source; self.path = path
    }

    private func acquire() async {
        if busy { await withCheckedContinuation { waiters.append($0) } } else { busy = true }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    /// The first page, or the page around `line` when it is past the first page.
    /// A line past the end (wrong number, file shrank) opens the first page instead.
    public func open(at line: Int? = nil) async throws -> TextWindow {
        await acquire()
        defer { release() }
        return try await openLocked(at: line)
    }

    /// The next page below the window. Returns at once when the window already reaches the end.
    public func loadMore() async throws -> TextWindow {
        await acquire()
        defer { release() }
        return try await loadMoreLocked()
    }

    /// The page above the window. A short or truncated page is prepended as read; the rest of the
    /// gap is read on until the window's first line is reached.
    public func loadEarlier() async throws -> TextWindow {
        await acquire()
        defer { release() }
        return try await loadEarlierLocked()
    }

    /// Makes sure `line` is loaded: no read when it already is, the next page when it is just past
    /// the window, otherwise a fresh window around it.
    public func reveal(line: Int) async throws -> TextWindow {
        await acquire()
        defer { release() }
        guard let w = window else { return try await openLocked(at: line) }
        if w.contains(line: line) { return w }
        if line > w.lastLine, line <= w.lastLine + Self.pageSize, w.hasMore {
            let more = try await loadMoreLocked()
            if more.contains(line: line) { return more }
        }
        return try await openLocked(at: line)
    }

    private func openLocked(at line: Int?) async throws -> TextWindow {
        let start = line.map { $0 > Self.pageSize ? $0 - Self.context : 1 } ?? 1
        do {
            return try await load(from: start)
        } catch let error as HCError where error.kind == "invalid_params" && start > 1 {
            return try await load(from: 1)
        }
    }

    private func loadMoreLocked() async throws -> TextWindow {
        guard var w = window else { return try await openLocked(at: nil) }
        guard w.hasMore else { return w }
        do {
            let page = try await read(from: w.lastLine + 1, count: Self.pageSize)
            w.lines += page.lines
            w.totalLines = page.total
        } catch let error as HCError where error.kind == "invalid_params" {
            w.totalLines = w.lastLine       // the file shrank: nothing more to load
        }
        window = w
        return w
    }

    private func loadEarlierLocked() async throws -> TextWindow {
        guard var w = window else { return try await openLocked(at: nil) }
        guard w.hasEarlier else { return w }
        let start = max(1, w.firstLine - Self.pageSize)
        var pre: [String] = []
        var total = w.totalLines
        do {
            // Each read returns from its offset up to its cap, so keep reading until the gap to
            // the window is filled. Every read returns at least one line (a marker if needed).
            while start + pre.count < w.firstLine {
                let from = start + pre.count
                let page = try await read(from: from, count: w.firstLine - from)
                // No progress (e.g. the file was emptied above the window): start over.
                guard !page.lines.isEmpty else { return try await openLocked(at: nil) }
                pre += page.lines
                total = page.total
            }
        } catch let error as HCError where error.kind == "invalid_params" {
            return try await openLocked(at: nil)    // the file shrank above the window
        }
        w.lines = pre + w.lines
        w.firstLine = start
        w.totalLines = total
        window = w
        return w
    }

    private func load(from start: Int) async throws -> TextWindow {
        let page = try await read(from: start, count: Self.pageSize)
        let w = TextWindow(firstLine: start, lines: page.lines, totalLines: page.total)
        window = w
        return w
    }

    /// Reads from `offset`. Returns one entry per line consumed, so `lines.count` is the advance.
    private func read(from offset: Int, count: Int) async throws -> (lines: [String], total: Int) {
        let r = try await source.read(path: path, offset: offset, limit: count)
        let complete = max(0, r.last - r.first + 1)
        var lines = Array(Self.split(r.text).prefix(complete))
        if lines.isEmpty, offset <= r.lines { lines = [Self.oversizedLine] }
        return (lines, r.lines)
    }

    /// Lines without their ends. Swift treats "\r\n" as one Character, so both ends are separators.
    static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }.map(String.init)
        if text.last == "\n" || text.last == "\r\n" { lines.removeLast() }
        return lines
    }
}
