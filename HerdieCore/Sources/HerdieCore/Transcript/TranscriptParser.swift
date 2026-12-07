import Foundation

/// One meaningful piece of a Claude Code transcript line. Everything else is skipped.
public enum TranscriptRecord: Equatable, Sendable {
    case user(uuid: String, text: String, imageCount: Int)
    case compactSummary(uuid: String, text: String)
    case assistantText(uuid: String, text: String)
    case thinking(uuid: String, text: String)
    case toolUse(id: String, name: String, input: JSONValue)
    case toolResult(toolUseID: String, text: String, isError: Bool)
    /// A slash command or `!` shell command typed into Claude Code (see `HarnessTags`).
    case command(uuid: String, text: String)
    /// A message Claude Code wrote itself: a background task finished, a teammate's message, shell output.
    /// `taskID` links a task notification to its task (a subagent's agent id).
    case notice(uuid: String, title: String, detail: String?, taskID: String? = nil)
}

/// Claude Code 2.1.x JSONL → records. The only file that knows the transcript format.
public enum TranscriptParser {
    public static let previewLimit = 4_000

    /// `includeSidechain`: keep `isSidechain` records. A subagent's own file (`subagents/agent-<id>.jsonl`)
    /// marks every record as sidechain; the main session file has none worth showing.
    public static func parse(line: String, includeSidechain: Bool = false) -> [TranscriptRecord] {
        guard !line.isEmpty, let record = try? JSONValue(parsing: line) else { return [] }
        if (!includeSidechain && record["isSidechain"] == .bool(true)) || record["isMeta"] == .bool(true) { return [] }
        let uuid = record["uuid"]?.stringValue ?? "noid-" + fnv1a64Hex(line)
        // A message typed while Claude worked and taken mid-turn: Claude Code records it only as this attachment.
        // Only a person's prompt: other modes carry task and teammate notifications.
        if record["type"]?.stringValue == "attachment" {
            let a = record["attachment"]
            guard a?["type"]?.stringValue == "queued_command", a?["commandMode"]?.stringValue == "prompt",
                  let prompt = a?["prompt"]?.stringValue else { return [] }
            return userRecords(uuid: uuid, text: prompt, images: 0)
        }
        guard let content = record["message"]?["content"] else { return [] }
        switch record["type"]?.stringValue {
        case "user": return user(uuid: uuid, content: content, compact: record["isCompactSummary"] == .bool(true))
        case "assistant": return assistant(uuid: uuid, content: content)
        default: return []
        }
    }

    /// The first `previewLimit` characters, plus how many were cut.
    public static func preview(_ text: String) -> String {
        // UTF-8 byte count >= character count, so this fast path never skips a needed cut.
        guard text.utf8.count > previewLimit else { return text }
        guard let end = text.index(text.startIndex, offsetBy: previewLimit, limitedBy: text.endIndex),
              end < text.endIndex else { return text }
        let cut = text.distance(from: end, to: text.endIndex)
        return String(text[..<end]) + "\n… \(cut) more characters"
    }

    /// Stable (unlike `Hasher`) id for records that carry no uuid.
    static func fnv1a64Hex(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    private static func user(uuid: String, content: JSONValue, compact: Bool) -> [TranscriptRecord] {
        if let text = content.stringValue {
            return compact ? [.compactSummary(uuid: uuid, text: preview(HarnessTags.clean(text)))] : userRecords(uuid: uuid, text: text, images: 0)
        }
        var out: [TranscriptRecord] = []
        var texts: [String] = []
        var images = 0
        for block in content.arrayValue ?? [] {
            switch block["type"]?.stringValue {
            case "tool_result":
                guard let id = block["tool_use_id"]?.stringValue else { continue }
                out.append(.toolResult(toolUseID: id, text: preview(resultText(block["content"])), isError: block["is_error"] == .bool(true)))
            case "text": if let t = block["text"]?.stringValue { texts.append(t) }
            // Only images Herdie can show: each one gets a chip, matched by position to `PastedImages.blocks`.
            case "image" where PastedImages.isBase64(block): images += 1
            default: continue
            }
        }
        if !texts.isEmpty || images > 0 {
            let text = texts.joined(separator: "\n")
            if compact {
                out.append(.compactSummary(uuid: uuid, text: preview(HarnessTags.clean(text))))
            } else {
                out += userRecords(uuid: uuid, text: text, images: images)
            }
        }
        return out
    }

    /// Harness parts become `command` / `notice` records (ids `<uuid>#h<n>`); plain text stays a `user` record.
    private static func userRecords(uuid: String, text: String, images: Int) -> [TranscriptRecord] {
        var out: [TranscriptRecord] = []
        var plain: [String] = []
        for (i, part) in HarnessTags.classify(text).enumerated() {
            switch part {
            case .text(let t): plain.append(t)
            case .command(let c): out.append(.command(uuid: "\(uuid)#h\(i)", text: preview(c)))
            case .notice(let title, let detail, let taskID):
                out.append(.notice(uuid: "\(uuid)#h\(i)", title: preview(title), detail: detail.map(preview), taskID: taskID))
            }
        }
        if !plain.isEmpty || images > 0 {
            // With images, the bubble shows them in place of Claude Code's `[Image #N]` markers.
            let text = plain.joined(separator: "\n")
            out.append(.user(uuid: uuid, text: preview(images > 0 ? PastedImages.stripPlaceholders(text) : text), imageCount: images))
        }
        return out
    }

    private static func assistant(uuid: String, content: JSONValue) -> [TranscriptRecord] {
        var out: [TranscriptRecord] = []
        for (i, block) in (content.arrayValue ?? []).enumerated() {
            switch block["type"]?.stringValue {
            case "text": if let t = block["text"]?.stringValue { out.append(.assistantText(uuid: "\(uuid)#\(i)", text: preview(t))) }
            case "thinking": if let t = block["thinking"]?.stringValue, !t.allSatisfy(\.isWhitespace) { out.append(.thinking(uuid: "\(uuid)#\(i)", text: preview(t))) }
            case "tool_use":
                guard let id = block["id"]?.stringValue, let name = block["name"]?.stringValue else { continue }
                out.append(.toolUse(id: id, name: name, input: cappedInput(block["input"] ?? .object([:]))))
            default: continue
            }
        }
        return out
    }

    /// Longest string kept inside a tool's input. A `Write` carries the whole file and an `Edit` both strings;
    /// kept whole, a day of chats holds every written file in memory.
    public static let inputLimit = 16_000
    /// Set to `true` at the top of a tool input whose strings were cut at `inputLimit`.
    public static let truncatedKey = "herdie_truncated"

    /// `input` with every string over `inputLimit` characters cut to that length, and `truncatedKey` set if any was.
    static func cappedInput(_ input: JSONValue) -> JSONValue {
        var cut = false
        func cap(_ value: JSONValue) -> JSONValue {
            switch value {
            case .string(let s) where s.utf8.count > inputLimit:
                guard s.count > inputLimit else { return value }
                cut = true
                return .string(String(s.prefix(inputLimit)))
            case .array(let a): return .array(a.map(cap))
            case .object(let o): return .object(o.mapValues(cap))
            default: return value
            }
        }
        let capped = cap(input)
        guard cut, case .object(var o) = capped else { return capped }
        o[truncatedKey] = .bool(true)
        return .object(o)
    }

    private static func resultText(_ content: JSONValue?) -> String {
        if let s = content?.stringValue { return s }
        return (content?.arrayValue ?? []).compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
    }
}
