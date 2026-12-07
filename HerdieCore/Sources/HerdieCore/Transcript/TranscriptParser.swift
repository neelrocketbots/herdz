import Foundation

/// One meaningful piece of a Claude Code transcript line. Everything else is skipped.
public enum TranscriptRecord: Equatable, Sendable {
    case user(uuid: String, text: String, imageCount: Int)
    case compactSummary(uuid: String, text: String)
    case assistantText(uuid: String, text: String)
    case thinking(uuid: String, text: String)
    case toolUse(id: String, name: String, input: JSONValue)
    case toolResult(toolUseID: String, text: String, isError: Bool)
}

/// Claude Code 2.1.x JSONL → records. The only file that knows the transcript format.
public enum TranscriptParser {
    public static let previewLimit = 4_000

    public static func parse(line: String) -> [TranscriptRecord] {
        guard !line.isEmpty, let record = try? JSONValue(parsing: line) else { return [] }
        if record["isSidechain"] == .bool(true) || record["isMeta"] == .bool(true) { return [] }
        let uuid = record["uuid"]?.stringValue ?? "noid-" + fnv1a64Hex(line)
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

    /// `hc send` wraps pasted text as `<hc from="t12">TEXT</hc>`; unwrap when the whole text is one envelope.
    static func unwrapHC(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<hc"), trimmed.hasSuffix("</hc>"),
              let open = trimmed.firstIndex(of: ">") else { return text }
        let tag = trimmed[trimmed.startIndex..<open]
        guard tag == "<hc" || tag.hasPrefix("<hc ") else { return text }
        let inner = trimmed[trimmed.index(after: open)...].dropLast("</hc>".count)
        guard !inner.contains("<hc") else { return text }
        return String(inner)
    }

    private static func user(uuid: String, content: JSONValue, compact: Bool) -> [TranscriptRecord] {
        if let text = content.stringValue {
            return compact ? [.compactSummary(uuid: uuid, text: preview(text))] : [.user(uuid: uuid, text: preview(unwrapHC(text)), imageCount: 0)]
        }
        var out: [TranscriptRecord] = []
        var texts: [String] = []
        var images = 0
        for block in content.arrayValue ?? [] {
            switch block["type"]?.stringValue {
            case "tool_result":
                guard let id = block["tool_use_id"]?.stringValue else { continue }
                out.append(.toolResult(toolUseID: id, text: preview(resultText(block["content"])), isError: block["is_error"] == .bool(true)))
            case "text": if let t = block["text"]?.stringValue { texts.append(unwrapHC(t)) }
            case "image": images += 1
            default: continue
            }
        }
        if !texts.isEmpty || images > 0 {
            let text = preview(texts.joined(separator: "\n"))
            out.append(compact ? .compactSummary(uuid: uuid, text: text) : .user(uuid: uuid, text: text, imageCount: images))
        }
        return out
    }

    private static func assistant(uuid: String, content: JSONValue) -> [TranscriptRecord] {
        var out: [TranscriptRecord] = []
        for (i, block) in (content.arrayValue ?? []).enumerated() {
            switch block["type"]?.stringValue {
            case "text": if let t = block["text"]?.stringValue { out.append(.assistantText(uuid: "\(uuid)#\(i)", text: preview(t))) }
            case "thinking": if let t = block["thinking"]?.stringValue { out.append(.thinking(uuid: "\(uuid)#\(i)", text: preview(t))) }
            case "tool_use":
                guard let id = block["id"]?.stringValue, let name = block["name"]?.stringValue else { continue }
                out.append(.toolUse(id: id, name: name, input: block["input"] ?? .object([:])))
            default: continue
            }
        }
        return out
    }

    private static func resultText(_ content: JSONValue?) -> String {
        if let s = content?.stringValue { return s }
        return (content?.arrayValue ?? []).compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
    }
}
