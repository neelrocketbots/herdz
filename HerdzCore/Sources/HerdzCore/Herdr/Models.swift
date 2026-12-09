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
    /// The program hc started (the shell, for a plain pane).
    public var pid: Int32?
    /// How that program ended, once `state` is "finished". Neither when hc doesn't know.
    public var exitCode: Int32?
    public var signal: Int32?

    public var id: String { address }

    enum CodingKeys: String, CodingKey {
        case address, argv, cwd, state, labels, name, title, turn, status, foreground, pid, signal
        case statusMs = "status_ms"
        case exitCode = "exit_code"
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
        pid = try? c.decodeIfPresent(Int32.self, forKey: .pid)
        exitCode = try? c.decodeIfPresent(Int32.self, forKey: .exitCode)
        signal = try? c.decodeIfPresent(Int32.self, forKey: .signal)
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

    /// A pane card's title: Claude's session title; else the command that runs, the shell's name at its
    /// prompt, or what the terminal was started with once it has finished.
    public var paneTitle: String {
        if isClaudeAgent { return title.isEmpty ? "Claude" : title }
        switch shellActivity {
        case .running(let command): return command
        case .prompt: return programName
        case .exited:
            guard let first = argv.first else { return programName }
            return ShellActivity.isShell(first) ? ShellActivity.base(first) : ShellActivity.commandLine(argv)
        }
    }

    /// What a non-agent pane is doing. hc reports the foreground program and how the terminal's own program
    /// ended; it has no exit code for a command run inside a shell.
    public var shellActivity: ShellActivity {
        guard isLive else { return .exited(code: exitCode, signal: signal) }
        guard let fg = foreground, let first = fg.argv.first ?? (fg.name.isEmpty ? nil : fg.name) else { return .prompt }
        // The shell itself is in front: its own pid, or (no pid to compare) a shell's name.
        if ShellActivity.isShell(first), pid == nil || pid == fg.pid { return .prompt }
        return .running(fg.argv.isEmpty ? fg.name : ShellActivity.commandLine(fg.argv))
    }
}

public enum ShellActivity: Equatable, Sendable {
    /// The shell waits for a command.
    case prompt
    /// This command line is in the foreground.
    case running(String)
    /// The terminal's program ended, with this code or signal when hc knows.
    case exited(code: Int32?, signal: Int32?)

    /// "exit 1", "signal 9"; nil while it runs or when hc doesn't know.
    public var endText: String? {
        guard case .exited(let code, let signal) = self else { return nil }
        if let code { return "exit \(code)" }
        if let signal { return "signal \(signal)" }
        return nil
    }

    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "elvish", "xonsh", "pwsh"]

    /// A program path or login name ("-zsh") without its directory or dash.
    static func base(_ program: String) -> String {
        let b = (program as NSString).lastPathComponent
        return b.hasPrefix("-") ? String(b.dropFirst()) : b
    }

    static func isShell(_ program: String) -> Bool { shells.contains(base(program)) }

    /// "sleep 100": the program's base name, then its arguments.
    static func commandLine(_ argv: [String]) -> String {
        guard let first = argv.first else { return "" }
        return ([base(first)] + argv.dropFirst()).joined(separator: " ")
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
