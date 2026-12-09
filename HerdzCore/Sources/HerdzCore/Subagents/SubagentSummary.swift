import Foundation

/// What Claude Code reports when a subagent ends: `<usage>` in a sync `Agent` result ("tool_uses: 12") or in a
/// task notice (`<tool_uses>12</tool_uses>`).
public struct SubagentUsage: Equatable, Sendable {
    public var toolUses: Int?
    public var durationMs: Int?
    public init(toolUses: Int?, durationMs: Int?) { self.toolUses = toolUses; self.durationMs = durationMs }

    public static func parse(_ text: String) -> SubagentUsage? {
        guard let open = text.range(of: "<usage>", options: .backwards),
              let close = text.range(of: "</usage>", range: open.upperBound..<text.endIndex) else { return nil }
        let body = text[open.upperBound..<close.lowerBound]
        func number(_ key: String) -> Int? {
            for marker in ["\(key): ", "<\(key)>"] {
                if let r = body.range(of: marker) { return Int(body[r.upperBound...].prefix(while: \.isNumber)) }
            }
            return nil
        }
        let usage = SubagentUsage(toolUses: number("tool_uses"), durationMs: number("duration_ms"))
        return usage.toolUses == nil && usage.durationMs == nil ? nil : usage
    }
}

/// One subagent as the Activity sheet and its own screen describe it: state, type and model, time, tool calls,
/// and the report it ended with.
public struct SubagentSummary: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case running, quiet, done, failed }

    public var status: Status
    public var type: String?
    public var model: String?
    /// When it started (Mac clock, seconds), for a running clock; nil when unknown.
    public var started: Int64?
    /// Finished: how long it ran. Running: how long so far at the listing's `now`.
    public var seconds: Int?
    public var toolUses: Int?
    /// Finished only: what it handed back.
    public var report: String?

    public init(status: Status, type: String?, model: String?, started: Int64?, seconds: Int?, toolUses: Int?, report: String?) {
        self.status = status; self.type = type; self.model = model; self.started = started
        self.seconds = seconds; self.toolUses = toolUses; self.report = report
    }

    public var isFinished: Bool { status == .done || status == .failed }

    /// `items`: the main transcript, which holds the `Agent` call and any task notice for it.
    public static func make(_ agent: SubagentState, items: [ChatItem], now: Int64) -> SubagentSummary {
        let call = items.lazy.compactMap { item -> ToolCall? in
            guard case .tool(let c) = item, Transcript.subagentTools.contains(c.name) else { return nil }
            if agent.meta?.toolUseID == c.id { return c }
            return c.result.flatMap { SubagentPaths.agentID(inResult: $0.text) } == agent.id ? c : nil
        }.first
        // The latest notice for it: a resumed subagent notifies again.
        var notice: (title: String, detail: String?)?
        for case .notice(_, let title, let detail, let taskID?) in items where taskID == agent.id { notice = (title, detail) }

        let syncResult = call?.result.flatMap { isLaunch($0.text) ? nil : $0 }
        var status: Status = switch agent.phase {
        case .running: .running
        case .quiet: .quiet
        case .done: .done
        }
        if status == .done, notice?.title.hasSuffix(" · failed") == true || syncResult?.isError == true { status = .failed }

        let usage = syncResult.flatMap { SubagentUsage.parse($0.text) }
        var seconds: Int?
        if let created = agent.created {
            seconds = Int(max(0, (status == .running || status == .quiet ? now : agent.modified) - created))
        }
        if status == .done || status == .failed, let ms = usage?.durationMs { seconds = ms / 1000 }

        var report: String?
        if status == .done || status == .failed {
            report = notice?.detail ?? syncResult.map { reportText($0.text) }
            if report?.isEmpty == true { report = nil }
        }
        return SubagentSummary(
            status: status,
            type: agent.meta?.agentType ?? call?.input["subagent_type"]?.stringValue,
            model: agent.meta?.model ?? call?.input["model"]?.stringValue,
            started: agent.created, seconds: seconds,
            toolUses: usage?.toolUses ?? agent.toolUses, report: report)
    }

    /// The async launch text ("Async agent launched successfully…"): not a report.
    static func isLaunch(_ text: String) -> Bool { text.hasPrefix("Async agent launched") }

    /// A sync result's report: the text before Claude Code's `agentId:` line and `<usage>` block.
    public static func reportText(_ text: String) -> String {
        var body = Substring(text)
        if let r = body.range(of: "\nagentId: ", options: .backwards) ?? (body.hasPrefix("agentId: ") ? body.startIndex..<body.startIndex : nil) {
            body = body[..<r.lowerBound]
        }
        if let r = body.range(of: "<usage>", options: .backwards) { body = body[..<r.lowerBound] }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The report's first line with words in it, without Markdown heading and emphasis marks.
    public var reportFirstLine: String? {
        guard let report else { return nil }
        for raw in report.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            if line.contains(where: { $0.isLetter || $0.isNumber }) { return line }
        }
        return nil
    }
}

/// Seconds as a short duration: "45s", "2m 05s", "1h 04m".
public enum ShortDuration {
    public static func text(_ seconds: Int) -> String {
        let s = max(0, seconds)
        switch s {
        case ..<60: return "\(s)s"
        case ..<3600: return "\(s / 60)m \(String(format: "%02d", s % 60))s"
        default: return "\(s / 3600)h \(String(format: "%02d", s % 3600 / 60))m"
        }
    }

    /// For VoiceOver: "2 minutes 5 seconds" ("2m" reads as metres).
    public static func spoken(_ seconds: Int) -> String {
        let s = max(0, seconds)
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        switch s {
        case ..<60: return unit(s, "second")
        case ..<3600: return s % 60 == 0 ? unit(s / 60, "minute") : unit(s / 60, "minute") + " " + unit(s % 60, "second")
        default: return s % 3600 / 60 == 0 ? unit(s / 3600, "hour") : unit(s / 3600, "hour") + " " + unit(s % 3600 / 60, "minute")
        }
    }
}

/// A message for a subagent, relayed by the main agent: Herdz can only type into the main agent's terminal, so it
/// asks the main agent to pass it on with Claude Code's `SendMessage` tool, whose `to` is the subagent's agent id
/// (the `agentId:` in the `Agent` result, and the `<id>` of `subagents/agent-<id>.jsonl`).
public enum SubagentRelay {
    static let lead = "Use SendMessage to tell your subagent \""
    static let idLead = "\" (agent id "
    static let textLead = "): "

    /// `Use SendMessage to tell your subagent "<description>" (agent id <id>): <text>`
    public static func message(description: String?, agentID: String, text: String) -> String {
        let name = (description?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Subagent"
        // One line, and no `"` to end the quote early.
        let quoted = name.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
        return lead + quoted + idLead + agentID + textLead + text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct Parsed: Equatable, Sendable {
        public var description: String
        public var agentID: String
        public var text: String
    }

    /// A relayed message back into its parts, so the chat can show it as "to <description>" and the text.
    public static func parse(_ message: String) -> Parsed? {
        guard message.hasPrefix(lead) else { return nil }
        let rest = message.dropFirst(lead.count)
        guard let q = rest.range(of: idLead) else { return nil }
        let description = rest[..<q.lowerBound]
        let afterID = rest[q.upperBound...]
        guard !description.contains("\n"), let t = afterID.range(of: textLead) else { return nil }
        let id = afterID[..<t.lowerBound]
        guard SubagentPaths.isValidID(id) else { return nil }
        return Parsed(description: String(description), agentID: String(id), text: String(afterID[t.upperBound...]))
    }
}
