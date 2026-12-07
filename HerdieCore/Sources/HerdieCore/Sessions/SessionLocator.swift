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
public struct SessionLocator: Sendable {
    public let configDirs: [String]
    let files: any RemoteFileReader

    public init(configDirs: [String], files: any RemoteFileReader) {
        self.configDirs = configDirs
        self.files = files
    }

    public func locate(pid: Int32) async throws -> SessionRef? {
        for dir in configDirs {
            guard let text = try await files.readText("\(dir)/sessions/\(pid).json"),
                  let info = try? JSONValue(parsing: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let sessionID = info["sessionId"]?.stringValue,
                  let cwd = info["cwd"]?.stringValue
            else { continue }
            return SessionRef(
                configDir: dir,
                sessionID: sessionID,
                cwd: cwd,
                transcriptPath: "\(dir)/projects/\(Self.projectSlug(cwd))/\(sessionID).jsonl",
                updatedAt: info["updatedAt"]?.int64Value
            )
        }
        return nil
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
