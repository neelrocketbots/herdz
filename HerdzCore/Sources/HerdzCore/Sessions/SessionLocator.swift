import Foundation

public protocol RemoteFileReader: Sendable {
    /// The file's text, or nil when it does not exist.
    func readText(_ path: String) async throws -> String?
}

public struct HCFileReader: RemoteFileReader {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    public func readText(_ path: String) async throws -> String? {
        do {
            return try await client.call("file.read", ["path": .string(path)], as: FileReadResult.self).text
        } catch let error as HCError where error.kind == "not_found" {
            return nil
        }
    }
}

public struct SessionRef: Equatable, Sendable {
    public var configDir: String
    public var sessionID: String
    public var cwd: String
    public var transcriptPath: String
    public var updatedAt: Int64?
    public init(configDir: String, sessionID: String, cwd: String, transcriptPath: String, updatedAt: Int64?) {
        self.configDir = configDir; self.sessionID = sessionID; self.cwd = cwd
        self.transcriptPath = transcriptPath; self.updatedAt = updatedAt
    }
}

/// Finds a Claude Code session file from a process id, with no hook:
/// `<configDir>/sessions/<pid>.json` → sessionId + cwd → `<configDir>/projects/<slug>/<sessionId>.jsonl`.
/// A pid file can be stale (a crashed claude, a reused pid, another config dir): files naming another pid or,
/// with `processStart`, another process start are skipped, and of the rest the newest wins.
public struct SessionLocator: Sendable {
    /// The process's start as `ps -o lstart=` prints it in UTC (Claude's `procStart`); nil or empty: unknown.
    public typealias ProcessStart = @Sendable (Int32) async throws -> String?

    public let configDirs: [String]
    let files: any RemoteFileReader
    let processStart: ProcessStart?

    public init(configDirs: [String], files: any RemoteFileReader, processStart: ProcessStart? = nil) {
        self.configDirs = configDirs
        self.files = files
        self.processStart = processStart
    }

    private struct Candidate {
        let ref: SessionRef
        let procStart: String?
        let startedAt: Int64?
        var recency: Int64 { ref.updatedAt ?? startedAt ?? 0 }
    }

    public func locate(pid: Int32) async throws -> SessionRef? {
        var candidates: [Candidate] = []
        for dir in configDirs {
            guard let text = try await files.readText("\(dir)/sessions/\(pid).json"),
                  let info = try? JSONValue(parsing: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let sessionID = info["sessionId"]?.stringValue,
                  let cwd = info["cwd"]?.stringValue
            else { continue }
            if let filePid = info["pid"]?.int64Value, filePid != Int64(pid) { continue }
            candidates.append(Candidate(
                ref: SessionRef(
                    configDir: dir,
                    sessionID: sessionID,
                    cwd: cwd,
                    transcriptPath: "\(dir)/projects/\(Self.projectSlug(cwd))/\(sessionID).jsonl",
                    updatedAt: info["updatedAt"]?.int64Value
                ),
                procStart: info["procStart"]?.stringValue,
                startedAt: info["startedAt"]?.int64Value
            ))
        }
        if let processStart, candidates.contains(where: { $0.procStart != nil || $0.startedAt != nil }) {
            // Can't read it: nothing to compare against, so every file stays.
            let raw = (try? await processStart(pid)) ?? nil
            try Task.checkCancellation()
            let started = raw.map(Self.squashSpaces) ?? ""
            if !started.isEmpty {
                let startedMs = Self.lstartMs(started)
                candidates = candidates.filter { c in
                    if let p = c.procStart { return Self.squashSpaces(p) == started }
                    // Written once the process ran: a file from before it started is an earlier process's.
                    if let at = c.startedAt, let startedMs { return at >= startedMs - Self.startSlackMs }
                    return true
                }
            }
        }
        var best: Candidate?
        for c in candidates {
            if let b = best, c.recency <= b.recency { continue }       // a tie keeps the earlier dir
            best = c
        }
        return best?.ref
    }

    /// `startedAt` may round below `ps`'s whole second.
    static let startSlackMs: Int64 = 2_000

    static func squashSpaces(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `Wed Dec 9 03:09:40 2026` (UTC, spaces squashed) in ms since 1970.
    static func lstartMs(_ s: String) -> Int64? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f.date(from: s).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
    }

    /// Prints the process's start like Claude's `procStart`.
    public static func processStartLine(pid: Int32) -> String { "TZ=UTC LC_ALL=C ps -o lstart= -p \(pid)" }

    public static func processStart(client: HCClient, pid: Int32) async throws -> String? {
        let result = try await client.call(
            "machine.exec", ["line": .string(processStartLine(pid: pid)), "timeout": .int(10)], as: ExecResult.self
        )
        return result.stdoutText
    }

    /// Claude Code's project folder name: every non-ASCII-alphanumeric character becomes `-`.
    public static func projectSlug(_ cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Lines like `/Users/x/.claude3/sessions` → `/Users/x/.claude3`, sorted.
    public static func parseConfigDirs(_ lsOutput: String) -> [String] {
        lsOutput.split(separator: "\n")
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespaces)
                while s.hasSuffix("/") { s.removeLast() }
                if s.hasSuffix("/sessions") { s.removeLast("/sessions".count) }
                return s
            }
            .filter { !$0.isEmpty }
            .sorted()
    }

    public static func discoverConfigDirs(client: HCClient) async throws -> [String] {
        let result = try await client.call(
            "machine.exec",
            ["line": .string(#"ls -d "$HOME"/.claude*/sessions 2>/dev/null"#), "timeout": .int(10)],
            as: ExecResult.self
        )
        return parseConfigDirs(result.stdoutText)
    }
}
