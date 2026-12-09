import Foundation

public struct ToolResult: Equatable, Sendable, Codable {
    public var text: String
    public var isError: Bool
    public init(text: String, isError: Bool) { self.text = text; self.isError = isError }
}

public struct ToolCall: Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var input: JSONValue
    public var result: ToolResult?
    public init(id: String, name: String, input: JSONValue, result: ToolResult?) {
        self.id = id; self.name = name; self.input = input; self.result = result
    }
}

public enum ChatItem: Equatable, Sendable, Identifiable, Codable {
    case user(id: String, text: String, imageCount: Int)
    case compactSummary(id: String, text: String)
    case assistant(id: String, text: String)
    case thinking(id: String, text: String)
    case tool(ToolCall)
    case newSession(id: String)
    /// A slash command or `!` shell command, shown as a user bubble.
    case command(id: String, text: String)
    /// A system row, expandable to `detail`. `taskID` links a task notification to its subagent.
    case notice(id: String, title: String, detail: String?, taskID: String? = nil)

    public var id: String {
        switch self {
        case .user(let id, _, _), .compactSummary(let id, _), .assistant(let id, _), .thinking(let id, _),
             .command(let id, _), .notice(let id, _, _, _): id
        case .tool(let call): call.id
        case .newSession(let id): "session:\(id)"
        }
    }
}

/// Chat items folded from transcript records. A `tool_use` and its `tool_result` become one item.
public struct Transcript: Equatable, Sendable, Codable {
    public private(set) var items: [ChatItem] = []
    private var orphanResults: [String: ToolResult] = [:]   // results seen before their tool_use (paging)

    public init() {}

    public mutating func append(_ records: [TranscriptRecord]) {
        for record in records { insert(record, at: items.endIndex) }
    }

    /// Records from an earlier page of the current session, in file order.
    /// They go at the start of the current session: just after the latest divider.
    public mutating func prepend(_ records: [TranscriptRecord]) {
        var index = currentSessionStart
        for record in records where insert(record, at: index) { index += 1 }
    }

    /// Index of the current session's first item: just after the latest divider, or 0.
    public var currentSessionStart: Int {
        items.lastIndex { if case .newSession = $0 { true } else { false } }.map { $0 + 1 } ?? 0
    }

    /// The items from `index` on. With `keepingResults`, a dropped tool call's result stays as an orphan,
    /// so reading that call's line again (paging) brings the result back.
    public func suffix(from index: Int, keepingResults: Bool) -> Transcript {
        suffix(from: index, keepingResultsWhere: { _ in keepingResults })
    }

    /// Like `suffix(from:keepingResults:)`, keeping the result only of the dropped calls `keep` accepts.
    func suffix(from index: Int, keepingResultsWhere keep: (ToolCall) -> Bool) -> Transcript {
        var out = Transcript()
        out.items = Array(items[min(index, items.count)...])
        out.orphanResults = orphanResults
        for case .tool(let call) in items[..<min(index, items.count)] {
            if let result = call.result, keep(call) { out.orphanResults[call.id] = result }
        }
        return out
    }

    /// Encoded size of the orphan results (kept for tool calls cut from a snapshot).
    var orphanBytes: Int {
        let encoder = JSONEncoder()
        return orphanResults.values.reduce(0) { $0 + ((try? encoder.encode($1).count) ?? 0) }
    }

    public mutating func startNewSession(id: String) {
        guard !items.contains(where: { $0.id == "session:\(id)" }) else { return }
        items.append(.newSession(id: id))
    }

    /// The tool call a permission prompt is for, when that is certain: exactly one open call since the
    /// latest divider, and not a subagent (`Task`/`Agent`), whose own calls are hidden as sidechain.
    /// Otherwise nil: parallel calls or a subagent's call could be what Claude is asking about.
    public var pendingToolUse: ToolCall? {
        let open = openToolCalls
        guard open.count == 1, let call = open.first, !Self.subagentTools.contains(call.name) else { return nil }
        return call
    }

    /// Tool calls without a result since the latest divider, newest first.
    public var openToolCalls: [ToolCall] {
        var open: [ToolCall] = []
        for item in items.reversed() {
            if case .newSession = item { break }
            if case .tool(let call) = item, call.result == nil { open.append(call) }
        }
        return open
    }

    /// Tools that start a subagent. Their calls become subagent cards.
    public static let subagentTools: Set<String> = ["Task", "Agent"]
    /// Claude Code's own bookkeeping calls (a subagent's report hand-back): not activity to show.
    public static let internalTools: Set<String> = ["SubagentHandback"]

    public var lastAssistantText: String? {
        for item in items.reversed() { if case .assistant(_, let text) = item { return text } }
        return nil
    }

    public func contains(userText: String) -> Bool {
        items.contains {
            switch $0 {
            case .user(_, let text, _), .command(_, let text): text == userText
            default: false
            }
        }
    }

    /// Returns true when an item was inserted at `index`.
    @discardableResult
    private mutating func insert(_ record: TranscriptRecord, at index: Int) -> Bool {
        let item: ChatItem
        switch record {
        case .toolResult(let id, let text, let isError):
            let result = ToolResult(text: text, isError: isError)
            if let i = items.firstIndex(where: { $0.id == id }), case .tool(var call) = items[i] {
                call.result = result
                items[i] = .tool(call)
            } else {
                orphanResults[id] = result
            }
            return false
        case .toolUse(let id, let name, let input):
            item = .tool(ToolCall(id: id, name: name, input: input, result: orphanResults.removeValue(forKey: id)))
        case .user(let uuid, let text, let images): item = .user(id: uuid, text: text, imageCount: images)
        case .compactSummary(let uuid, let text): item = .compactSummary(id: uuid, text: text)
        case .assistantText(let uuid, let text): item = .assistant(id: uuid, text: text)
        case .thinking(let uuid, let text): item = .thinking(id: uuid, text: text)
        case .command(let uuid, let text): item = .command(id: uuid, text: text)
        case .notice(let uuid, let title, let detail, let taskID): item = .notice(id: uuid, title: title, detail: detail, taskID: taskID)
        }
        guard !items.contains(where: { $0.id == item.id }) else { return false }
        items.insert(item, at: index)
        return true
    }
}

extension TranscriptRecord {
    /// The id of the chat item this record becomes; nil for a tool result, which joins its call.
    var itemID: String? {
        switch self {
        case .toolResult: nil
        case .toolUse(let id, _, _): id
        case .user(let uuid, _, _), .compactSummary(let uuid, _), .assistantText(let uuid, _), .thinking(let uuid, _),
             .command(let uuid, _), .notice(let uuid, _, _, _): uuid
        }
    }
}
