import Foundation

/// What the text of a user record really is. Claude Code writes its own messages (slash commands,
/// `!` shell commands, background task notices, teammate messages, reminders) as user records,
/// marked with tags. Tags it doesn't know stay as text.
public enum HarnessContent: Equatable, Sendable {
    /// Ordinary user text, with reminders and `hc` envelopes removed.
    case text(String)
    /// A slash command (`/name args`) or a shell command (`! cmd`) typed into Claude Code.
    case command(String)
    /// A system line, expandable to `detail` when there is one. `taskID` is a task notification's
    /// `<task-id>`: for a subagent, its agent id.
    case notice(title: String, detail: String?, taskID: String? = nil)
}

public enum HarnessTags {
    /// Blocks removed wherever they appear.
    static let hiddenBlocks = ["system-reminder", "local-command-caveat"]

    public static func classify(_ raw: String) -> [HarnessContent] {
        let text = clean(raw)
        if text.isEmpty || text.hasPrefix("<local-command-stdout>") { return [] }
        // Esc mid-turn: Claude Code's own line, with any message queued meanwhile after it in the same record.
        // After Deny or Skip it says "for tool use": the tool row already shows that, so no row of its own.
        if let rest = afterInterrupt(text) {
            return (text.hasPrefix(interruptPrefix + " for tool use]") ? [] : [.notice(title: "Interrupted", detail: nil)]) + classify(rest)
        }
        if text.hasPrefix("<command-"), let name = body(of: "command-name", in: text), onlyCommandBlocks(text) {
            return [.command(commandLine(name: name, args: body(of: "command-args", in: text)))]
        }
        if text.hasPrefix("<bash-input>"), let input = body(of: "bash-input", in: text) {
            return [.command("! " + input.trimmingCharacters(in: .whitespacesAndNewlines))]
        }
        if text.hasPrefix("<bash-stdout>") || text.hasPrefix("<bash-stderr>") { return [shellOutput(text)] }
        if text.hasPrefix("<task-notification>") {
            return blocks("task-notification", in: text).compactMap(taskNotice)
        }
        let messages = blocks("teammate-message", in: text).filter { $0.attributes["teammate_id"] != nil }
        if !messages.isEmpty {
            // The text around the blocks is Claude Code's own preamble for the model: dropped.
            return messages.map { .notice(title: "Message from \($0.attributes["teammate_id"]!)", detail: nonEmpty($0.body)) }
        }
        return [.text(text)]
    }

    /// `[Request interrupted by user]` (or `… for tool use]`) at the start of `text`: what follows it, else nil.
    static func afterInterrupt(_ text: String) -> String? {
        guard text.hasPrefix(interruptPrefix), let close = text.firstIndex(of: "]") else { return nil }
        let tail = text[text.index(after: close)...]
        let inside = text[text.index(text.startIndex, offsetBy: interruptPrefix.count)..<close]
        guard inside.isEmpty || inside == " for tool use" else { return nil }
        return String(tail)
    }

    static let interruptPrefix = "[Request interrupted by user"

    /// The text without reminder blocks and `hc` envelopes, trimmed.
    public static func clean(_ raw: String) -> String {
        stripEnvelopes(removeBlocks(hiddenBlocks, from: raw)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Block: Equatable {
        var attributes: [String: String]
        var body: String
    }

    /// True when `text` is nothing but `command-*` blocks (and whitespace between them).
    static func onlyCommandBlocks(_ text: String) -> Bool {
        var rest = text[...]
        while true {
            rest = rest.drop(while: \.isWhitespace)
            if rest.isEmpty { return true }
            guard rest.hasPrefix("<command-"), let nameEnd = rest.firstIndex(of: ">") else { return false }
            let name = String(rest[rest.index(after: rest.startIndex)..<nameEnd])
            guard !name.contains(where: \.isWhitespace),
                  let close = rest[rest.index(after: nameEnd)...].range(of: "</" + name + ">") else { return false }
            rest = rest[close.upperBound...]
        }
    }

    /// Every well-formed `<name …>body</name>` in `text`, in order. Unclosed tags are skipped.
    /// An unclosed opening tag ends the scan (nothing later can close it either). Attribute values
    /// containing `>` are not supported: the tag is then read as ending early and the record falls back to text.
    static func blocks(_ name: String, in text: String) -> [Block] {
        var out: [Block] = []
        var rest = text[...]
        while let open = rest.range(of: "<" + name) {
            let after = open.upperBound
            guard after < rest.endIndex, rest[after] == ">" || rest[after].isWhitespace,
                  let tagEnd = rest[after...].firstIndex(of: ">"),
                  let close = rest[rest.index(after: tagEnd)...].range(of: "</" + name + ">")
            else {
                // Unclosed (or not a tag): stop if no closing tag exists anywhere after it, to avoid a quadratic rescan.
                if rest[after...].range(of: "</" + name + ">") == nil { break }
                rest = rest[after...]; continue
            }
            out.append(Block(
                attributes: attributes(rest[after..<tagEnd]),
                body: String(rest[rest.index(after: tagEnd)..<close.lowerBound])
            ))
            rest = rest[close.upperBound...]
        }
        return out
    }

    static func body(of name: String, in text: String) -> String? { blocks(name, in: text).first?.body }

    /// `key="value"` pairs from inside an opening tag.
    static func attributes(_ s: Substring) -> [String: String] {
        var out: [String: String] = [:]
        var rest = s
        while let eq = rest.firstIndex(of: "=") {
            let key = rest[..<eq].split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
            let quote = rest.index(after: eq)
            guard quote < rest.endIndex, rest[quote] == "\"",
                  let end = rest[rest.index(after: quote)...].firstIndex(of: "\"") else { break }
            if !key.isEmpty { out[key] = String(rest[rest.index(after: quote)..<end]) }
            rest = rest[rest.index(after: end)...]
        }
        return out
    }

    /// Removes each well-formed block of the given names, and one newline after it.
    static func removeBlocks(_ names: [String], from text: String) -> String {
        var s = text
        for name in names where s.contains("<" + name) {
            var out = ""
            var rest = s[...]
            while let open = rest.range(of: "<" + name),
                  let close = rest[open.upperBound...].range(of: "</" + name + ">") {
                out += rest[..<open.lowerBound]
                var next = close.upperBound
                if next < rest.endIndex, rest[next] == "\n" { next = rest.index(after: next) }
                rest = rest[next...]
            }
            out += rest
            s = out
        }
        return s
    }

    /// `hc send` wraps text as `<hc from="t12">TEXT</hc>`. Removes every `<hc>` / `<hc …>` / `</hc>` tag, keeping the text.
    static func stripEnvelopes(_ text: String) -> String {
        guard text.contains("<hc") else { return text }
        var out = ""
        var rest = text[...]
        while let open = rest.range(of: "<hc") {
            out += rest[..<open.lowerBound]
            let after = open.upperBound
            if after < rest.endIndex, rest[after] == ">" {
                rest = rest[rest.index(after: after)...]
            } else if after < rest.endIndex, rest[after] == " ", let end = rest[after...].firstIndex(of: ">") {
                rest = rest[rest.index(after: end)...]
            } else {
                out += rest[open]          // "<hcx…": not an envelope
                rest = rest[after...]
            }
        }
        out += rest
        return out.replacingOccurrences(of: "</hc>", with: "")
    }

    static func commandLine(name: String, args: String?) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slash = n.hasPrefix("/") ? n : "/" + n
        let a = args?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return a.isEmpty ? slash : slash + " " + a
    }

    /// Lines of a `!` command's output shown without opening it.
    static let shellPreviewLines = 2

    /// The output itself, not a label: its first lines show at once (under the `! cmd` bubble), the rest opens.
    private static func shellOutput(_ text: String) -> HarnessContent {
        let out = nonEmpty(body(of: "bash-stdout", in: text))
        let err = nonEmpty(body(of: "bash-stderr", in: text))
        guard out != nil || err != nil else { return .notice(title: "No output", detail: nil) }
        let all = [out, err].compactMap { $0 }.joined(separator: "\n")
        let lines = all.split(separator: "\n", omittingEmptySubsequences: false)
        // Short enough to show whole in two lines: nothing to open.
        guard lines.count > shellPreviewLines || all.count > 160 else { return .notice(title: all, detail: nil) }
        return .notice(title: lines.prefix(shellPreviewLines).joined(separator: "\n"), detail: all)
    }

    /// Notices without a summary (fork notes, internal bookkeeping) are hidden.
    private static func taskNotice(_ block: Block) -> HarnessContent? {
        guard let summary = nonEmpty(body(of: "summary", in: block.body)) else { return nil }
        return .notice(title: taskTitle(unescaped(summary), status: body(of: "status", in: block.body)),
                       detail: nonEmpty(body(of: "result", in: block.body)),
                       taskID: nonEmpty(body(of: "task-id", in: block.body)))
    }

    /// `Background command "Run tests" completed (exit code 0)` reads "Run tests · done"; other summaries stay as they are.
    static func taskTitle(_ summary: String, status: String?) -> String {
        guard let open = summary.firstIndex(of: "\""), let close = summary.lastIndex(of: "\""), open < close,
              summary.hasPrefix("Background command ") || summary.hasPrefix("Agent ")
        else { return summary }
        let name = String(summary[summary.index(after: open)..<close])
        let rest = summary[summary.index(after: close)...]
        let outcome: String
        switch status?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "failed":
            let code = rest.split(whereSeparator: { !$0.isNumber }).last.map(String.init)
            outcome = code.map { "failed (exit \($0))" } ?? "failed"
        case "killed", "stopped": outcome = "stopped"
        default: outcome = "done"
        }
        return "\(name) · \(outcome)"
    }

    private static func unescaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
