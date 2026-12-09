import Foundation

/// What the approve sheet shows for one permission prompt: a question, the full request, then the decisions.
public struct ApprovalPrompt: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// The pending tool call is known: Allow and Deny.
        case ready
        /// Herdr reports a prompt but Claude Code hasn't written the request yet. No decisions while reading.
        case reading
        /// Gave up reading the request: only Deny.
        case unreadable
    }

    public var status: Status
    /// "Run this command?", "Edit README.md?", …
    public var question: String
    /// The tool's name ("Bash", "Edit") for the request card; nil when the request is unknown.
    public var tool: String?
    /// The command, path, pattern or URL, in full. Never truncated here (see `isTruncated`).
    public var target: String?
    public var diff: [DiffLine]
    public var added: Int
    public var removed: Int
    public var decisions: [ApprovalDecision]
    /// The request was longer than Herdie keeps (`TranscriptParser.inputLimit` per string): only its start shows.
    public var isTruncated = false
    /// Set when the call isn't in the transcript yet (`UnwrittenCall`): the card is bound to hc's status and the screen.
    public var unwritten: UnwrittenCall?
    /// For an unwritten call, the prompt as the Mac shows it (`PromptScreen.promptBlock`): the request comes from there.
    public var screenLines: [String] = []

    /// A target longer than this many lines, or than `wideTarget` characters, opens the sheet large.
    public static let shortTargetLines = 2
    public static let wideTarget = 80

    public init(pending: ToolCall?, isReading: Bool = false) {
        guard let pending else {
            status = isReading ? .reading : .unreadable
            question = isReading ? "Reading the prompt…" : "Couldn't read this prompt"
            tool = nil; target = nil; diff = []; added = 0; removed = 0
            decisions = isReading ? [] : [.no]
            return
        }
        let summary = ToolSummary(pending)
        status = .ready
        question = switch pending.name {
        case "Bash": "Run this command?"
        case "Edit", "MultiEdit", "NotebookEdit", "Write", "Read": "\(summary.title)?"
        default: "Use \(summary.title)?"
        }
        tool = pending.name
        target = summary.target
        diff = summary.diff
        added = summary.diff.count(where: { $0.kind == .added })
        removed = summary.diff.count(where: { $0.kind == .removed })
        decisions = [.yes, .no]
        isTruncated = pending.input[TranscriptParser.truncatedKey] == .bool(true)
    }

    /// A call Claude Code hasn't written yet: the tool and detail from hc's msg, the request from the screen.
    public init(unwritten call: UnwrittenCall, screen: PromptScreen) {
        status = .ready
        let file = (call.detail as NSString).lastPathComponent
        let isPath = call.detail.hasPrefix("/") || call.detail.hasPrefix("~/")
        question = call.tool == "Bash" ? "Run this command?" : isPath && !file.isEmpty ? "\(call.tool) \(file)?" : "Use \(call.tool)?"
        tool = call.tool
        target = call.detail
        diff = []; added = 0; removed = 0
        decisions = [.yes, .no]
        isTruncated = call.isTruncated
        unwritten = call
        screenLines = screen.promptBlock
    }

    /// The target is a file path (a file tool's), not a command or pattern: it may be shown shortened.
    public var targetIsPath: Bool {
        guard unwritten == nil, let tool, let target, target.hasPrefix("/") else { return false }
        return ["Read", "Write", "Edit", "MultiEdit", "NotebookEdit"].contains(tool)
    }

    public static func label(_ decision: ApprovalDecision) -> String {
        switch decision {
        case .yes: "Allow"
        case .no: "Deny"
        }
    }

    /// True when the sheet must open at its large detent so the whole request fits above the decisions:
    /// any diff, a long or multi-line target, or an accessibility text size.
    public func opensLarge(accessibilitySize: Bool) -> Bool {
        if accessibilitySize || !diff.isEmpty || !screenLines.isEmpty { return true }
        guard let target else { return false }
        let lines = target.split(separator: "\n", omittingEmptySubsequences: false).count
        return lines > Self.shortTargetLines || target.count > Self.wideTarget
    }

    /// "3 lines added, 1 removed", for VoiceOver; nil without a diff.
    public var spokenDiffStats: String? {
        guard added + removed > 0 else { return nil }
        return (isTruncated ? "At least " : "") + "\(added) line\(added == 1 ? "" : "s") added, \(removed) removed"
    }

    /// "+N −M", with a trailing "+" when the request was cut (the counts are of its start only).
    public var diffStats: String? {
        guard added + removed > 0 else { return nil }
        return "+\(added) −\(removed)" + (isTruncated ? "+" : "")
    }
}
