import Foundation

/// `agent-<id>.meta.json`, written by Claude Code beside each subagent transcript (2.1.x).
/// `finished` is absent while the subagent runs and `true` once it ends.
public struct SubagentMeta: Equatable, Sendable {
    public var agentType: String?
    public var description: String?
    /// The main transcript's `Agent` / `Task` tool_use that started it.
    public var toolUseID: String?
    /// As asked for: an alias (`sonnet`) or a model id.
    public var model: String?
    public var finished: Bool

    public init(agentType: String?, description: String?, toolUseID: String?, model: String?, finished: Bool) {
        self.agentType = agentType; self.description = description; self.toolUseID = toolUseID
        self.model = model; self.finished = finished
    }

    public static func parse(_ text: String) -> SubagentMeta? {
        guard let v = try? JSONValue(parsing: text.trimmingCharacters(in: .whitespacesAndNewlines)), v.objectValue != nil else { return nil }
        return SubagentMeta(agentType: v["agentType"]?.stringValue, description: v["description"]?.stringValue,
                            toolUseID: v["toolUseId"]?.stringValue, model: v["model"]?.stringValue,
                            finished: v["finished"] == .bool(true))
    }
}

/// One `agent-<id>.jsonl` in a session's `subagents` folder and when it was last written (Mac clock, seconds).
public struct SubagentFile: Equatable, Sendable {
    public var id: String
    public var modified: Int64
    /// When the file was made: the subagent's start (Mac clock, seconds). Nil from an older listing.
    public var created: Int64?
    /// Its tool calls so far, counted on the Mac; nil when not counted (written over `quietAfter` ago).
    public var toolUses: Int?
    public init(id: String, modified: Int64, created: Int64? = nil, toolUses: Int? = nil) {
        self.id = id; self.modified = modified; self.created = created; self.toolUses = toolUses
    }
}

public struct SubagentListing: Equatable, Sendable {
    /// The Mac's clock when listed, so ages never mix the phone's clock with the Mac's.
    public var now: Int64
    /// Newest first.
    public var files: [SubagentFile]
    public init(now: Int64, files: [SubagentFile]) { self.now = now; self.files = files }
}

/// Where a session's subagents live: `<projects>/<slug>/<sessionId>/subagents/agent-<id>.jsonl` (+ `.meta.json`).
public enum SubagentPaths {
    public static func directory(transcriptPath: String) -> String {
        let base = transcriptPath.hasSuffix(".jsonl") ? String(transcriptPath.dropLast(".jsonl".count)) : transcriptPath
        return base + "/subagents"
    }

    public static func transcript(directory: String, id: String) -> String { "\(directory)/agent-\(id).jsonl" }
    public static func meta(directory: String, id: String) -> String { "\(directory)/agent-\(id).meta.json" }

    /// Prints the Mac's time, then `<birth> <mtime> <tool calls|-> agent-<id>.jsonl` per transcript. A missing
    /// folder is an empty list. Tool calls are counted only in files written within `SubagentPhase.quietAfter`
    /// (the running ones and the just finished): an unescaped `"type":"tool_use"` occurs only as a block's own key,
    /// since quotes inside JSON strings are escaped.
    public static func listLine(directory: String) -> String {
        "cd \(ShellQuote.single(directory)) 2>/dev/null || { date +%s; exit 0; }; now=$(date +%s); echo \"$now\"; "
            + "for f in agent-*.jsonl; do [ -f \"$f\" ] || continue; set -- $(stat -f '%B %m' \"$f\"); n=-; "
            + "[ $((now - $2)) -le \(SubagentPhase.quietAfter) ] && n=$(grep -o '\"type\":\"tool_use\"' \"$f\" | wc -l | tr -d ' '); "
            + "echo \"$1 $2 $n $f\"; done; exit 0"
    }

    /// Ids are what Claude Code writes (hex, or a teammate's name and hex): letters, digits, `-` and `_` only.
    static func isValidID(_ id: Substring) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public static func parseListing(_ text: String) -> SubagentListing? {
        var lines = text.split(separator: "\n").makeIterator()
        guard let first = lines.next(), let now = Int64(first.trimmingCharacters(in: .whitespaces)) else { return nil }
        var files: [SubagentFile] = []
        while let line = lines.next() {
            // `<birth> <mtime> <count|-> <name>`, or the older `<mtime> <name>`.
            let four = line.split(separator: " ", maxSplits: 3)
            let parts: [Substring], created: Int64?, toolUses: Int?
            if four.count == 4, let birth = Int64(four[0]), Int64(four[1]) != nil {
                parts = [four[1], four[3]]; created = birth; toolUses = Int(four[2])
            } else {
                parts = line.split(separator: " ", maxSplits: 1); created = nil; toolUses = nil
            }
            guard parts.count == 2, let modified = Int64(parts[0]),
                  parts[1].hasPrefix("agent-"), parts[1].hasSuffix(".jsonl") else { continue }
            let id = parts[1].dropFirst("agent-".count).dropLast(".jsonl".count)
            guard isValidID(id) else { continue }
            files.append(SubagentFile(id: String(id), modified: modified, created: created, toolUses: toolUses))
        }
        files.sort { ($0.modified, $0.id) > ($1.modified, $1.id) }
        return SubagentListing(now: now, files: files)
    }

    /// `agentId: a0488432e75874073` in an `Agent` tool result (the async launch text), or `agent_id: aname-…` (a named
    /// subagent, spawned as a teammate), or nil.
    public static func agentID(inResult text: String) -> String? {
        guard let r = text.range(of: "agentId: ") ?? text.range(of: "agent_id: ") else { return nil }
        let id = text[r.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return id.isEmpty ? nil : String(id)
    }
}

public enum SubagentPhase: Equatable, Sendable {
    case running
    /// Not finished, but nothing written for `SubagentPhase.quietAfter`: stuck, waiting, or its session died.
    case quiet
    case done

    public static let quietAfter: Int64 = 600

    public static func of(meta: SubagentMeta?, modified: Int64, now: Int64) -> SubagentPhase {
        if meta?.finished == true { return .done }
        return now - modified > quietAfter ? .quiet : .running
    }
}

/// One subagent as the chat shows it.
public struct SubagentState: Equatable, Sendable, Identifiable {
    public var id: String
    public var meta: SubagentMeta?
    /// Last write to its transcript (Mac clock, seconds).
    public var modified: Int64
    public var phase: SubagentPhase
    /// Its own transcript, read while it runs (nil when not read). May be cached from an earlier refresh.
    public var transcript: Transcript?
    /// When `transcript` was last actually read: the listing's `now` (Mac clock, seconds) of the refresh
    /// that read it. A cached transcript keeps its old time; nil when never read.
    public var transcriptReadAtSec: Int?
    /// When its transcript was made: its start (Mac clock, seconds); nil when unknown.
    public var created: Int64?
    /// Its tool calls, as last counted on the Mac; nil when never counted.
    public var toolUses: Int?

    public init(id: String, meta: SubagentMeta?, modified: Int64, phase: SubagentPhase, transcript: Transcript?,
                transcriptReadAtSec: Int? = nil, created: Int64? = nil, toolUses: Int? = nil) {
        self.id = id; self.meta = meta; self.modified = modified; self.phase = phase; self.transcript = transcript
        self.transcriptReadAtSec = transcriptReadAtSec; self.created = created; self.toolUses = toolUses
    }

    /// The newest thing it said or did, one line: assistant text, else the latest tool call's title.
    public var lastLine: String? {
        guard let items = transcript?.items else { return nil }
        for item in items.reversed() {
            switch item {
            case .assistant(_, let text):
                if let line = text.split(separator: "\n").first(where: { !$0.allSatisfy(\.isWhitespace) }) { return String(line) }
            case .tool(let call) where !Transcript.internalTools.contains(call.name):
                let s = ToolSummary(call)
                return [s.title, s.target].compactMap { $0 }.joined(separator: " · ")
            default: continue
            }
        }
        return nil
    }
}

/// What the chat knows about a session's subagents, keyed for the cards and notices.
public struct SubagentSnapshot: Equatable, Sendable {
    public var now: Int64
    /// Newest first.
    public var agents: [SubagentState]

    public init(now: Int64, agents: [SubagentState]) { self.now = now; self.agents = agents }
    public static let empty = SubagentSnapshot(now: 0, agents: [])

    public var runningCount: Int { agents.count { $0.phase == .running } }

    public func agent(id: String) -> SubagentState? { agents.first { $0.id == id } }

    /// The same agents as `other`, apart from when they were listed (`now`) and read (`transcriptReadAtSec`).
    /// Both move on every listing while anything runs; the cards don't need them (running times tick on the
    /// phone's clock), so a view need not redraw for them.
    public func sameAgents(as other: SubagentSnapshot) -> Bool {
        guard agents.count == other.agents.count else { return false }
        return zip(agents, other.agents).allSatisfy { a, b in
            var a = a, b = b
            a.transcriptReadAtSec = nil; b.transcriptReadAtSec = nil
            return a == b
        }
    }

    /// The subagent an `Agent` / `Task` card stands for: by the meta's `toolUseId`, else the
    /// `agentId:` line in the call's result.
    public func agent(for call: ToolCall) -> SubagentState? {
        guard Transcript.subagentTools.contains(call.name) else { return nil }
        if let byMeta = agents.first(where: { $0.meta?.toolUseID == call.id }) { return byMeta }
        guard let text = call.result?.text, let id = SubagentPaths.agentID(inResult: text) else { return nil }
        return agent(id: id)
    }
}
