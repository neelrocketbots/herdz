import Foundation

public struct AgentStatus: Decodable, Sendable, Equatable {
    public var state: String
    public var app: String?
    public var msg: String?
    public var kind: String?
    public var title: String?

    public init(state: String, app: String? = nil, msg: String? = nil, kind: String? = nil, title: String? = nil) {
        self.state = state; self.app = app; self.msg = msg; self.kind = kind; self.title = title
    }

    public enum Phase: Sendable, Equatable { case idle, working, done, blocked, error, other(String) }

    public var phase: Phase {
        switch state {
        case "idle": .idle
        case "working": .working
        case "done": .done
        case "blocked": .blocked
        case "error": .error
        default: .other(state)
        }
    }
}

public struct Foreground: Decodable, Sendable, Equatable {
    public var pid: Int32
    public var name: String
    public var argv: [String]
    public var cwd: String

    enum CodingKeys: String, CodingKey { case pid, name, argv, cwd }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = try c.decode(Int32.self, forKey: .pid)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        argv = try c.decodeIfPresent([String].self, forKey: .argv) ?? []
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
    }
}

public struct Terminal: Decodable, Sendable, Equatable, Identifiable {
    public var address: String
    public var argv: [String]
    public var cwd: String
    public var state: String
    public var labels: [String: String]
    public var name: String?
    public var title: String
    public var turn: UInt64
    public var statusMs: UInt64?
    public var status: AgentStatus?
    public var foreground: Foreground?

    public var id: String { address }

    enum CodingKeys: String, CodingKey {
        case address, argv, cwd, state, labels, name, title, turn, status, foreground
        case statusMs = "status_ms"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        address = try c.decode(String.self, forKey: .address)
        argv = try c.decodeIfPresent([String].self, forKey: .argv) ?? []
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? "live"
        labels = try c.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        name = try c.decodeIfPresent(String.self, forKey: .name)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        turn = try c.decodeIfPresent(UInt64.self, forKey: .turn) ?? 0
        statusMs = try c.decodeIfPresent(UInt64.self, forKey: .statusMs)
        status = try c.decodeIfPresent(AgentStatus.self, forKey: .status)
        foreground = try c.decodeIfPresent(Foreground.self, forKey: .foreground)
    }

    public var isLive: Bool { state == "live" }

    /// Herdr's own report (`status.app`) wins; otherwise the foreground program's name.
    public var isClaudeAgent: Bool {
        guard isLive else { return false }
        if status?.app == "claude-code" { return true }
        if let first = foreground?.argv.first {
            return (first as NSString).lastPathComponent == "claude"
        }
        return false
    }

    public var displayName: String {
        if let w = labels["where"], !w.isEmpty { return w }
        if let n = name, !n.isEmpty { return n }
        return (cwd as NSString).lastPathComponent
    }

    public var spaceID: String? { labels["herdr.space"] }
    public var tabID: String? { labels["herdr.tab"] }

    /// The turn the user last saw, shared with the desktop app (`herdr.seen`). Nil when missing or not a number.
    public var seenTurn: UInt64? { labels["herdr.seen"].flatMap { UInt64($0) } }

    /// Finished a turn nobody has looked at yet, on the phone or the Mac.
    public var isUnseen: Bool { turn > (seenTurn ?? 0) }

    /// The program in the pane: foreground argv[0] without its path or login dash, else Herdr's names for it.
    public var programName: String {
        if let fg = foreground {
            if let first = fg.argv.first {
                let base = (first as NSString).lastPathComponent
                let trimmed = base.hasPrefix("-") ? String(base.dropFirst()) : base
                if !trimmed.isEmpty { return trimmed }
            }
            if !fg.name.isEmpty { return fg.name }
        }
        if let first = argv.first {
            let base = (first as NSString).lastPathComponent
            if !base.isEmpty { return base }
        }
        return "Terminal"
    }

    /// A pane card's title: Claude's session title, or the program name for anything else.
    public var paneTitle: String {
        if isClaudeAgent { return title.isEmpty ? "Claude" : title }
        return programName
    }
}

public struct HelloResult: Decodable, Sendable {
    public var version: String
    public var generation: Int
    public var methods: [String]
}

public struct FileReadResult: Decodable, Sendable {
    public var first: Int
    public var last: Int
    public var lines: Int
    public var text: String
    public init(first: Int, last: Int, lines: Int, text: String) {
        self.first = first; self.last = last; self.lines = lines; self.text = text
    }
}

public struct ExecResult: Decodable, Sendable {
    public var code: Int32?
    /// Base64, as hc sends it.
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    /// hc cut stdout at its 8 MiB cap.
    public var truncated: Bool?

    enum CodingKeys: String, CodingKey {
        case code, stdout, stderr, truncated
        case timedOut = "timed_out"
    }

    public init(code: Int32?, stdout: Data, stderr: String = "", timedOut: Bool = false, truncated: Bool = false) {
        self.code = code
        self.stdout = stdout.base64EncodedString()
        self.stderr = Data(stderr.utf8).base64EncodedString()
        self.timedOut = timedOut
        self.truncated = truncated
    }

    public var stdoutData: Data? { Data(base64Encoded: stdout) }

    public var stdoutText: String { Data(base64Encoded: stdout).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    public var stderrText: String { Data(base64Encoded: stderr).map { String(decoding: $0, as: UTF8.self) } ?? "" }
}
