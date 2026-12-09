import Foundation

public struct DiffLine: Equatable, Sendable {
    public enum Kind: Sendable { case removed, added, context }
    public var kind: Kind
    public var text: String
    public init(kind: Kind, text: String) { self.kind = kind; self.text = text }
}

/// What a tool call is about, for chat rows and the approve sheet.
public struct ToolSummary: Equatable, Sendable {
    public var title: String
    public var target: String?
    public var diff: [DiffLine]
    /// What you answered: a question's answers ("Which colour? → Red"), a plan's approval or feedback, a deny's note.
    public var outcome: String?

    /// `includeDiff: false` skips building the diff (it splits whole files): for a collapsed chat row.
    public init(_ call: ToolCall, includeDiff: Bool = true) {
        self.init(full: call)
        if !includeDiff { diff = [] }
        outcome = Self.outcome(call)
    }

    private init(full call: ToolCall) {
        let input = call.input
        let path = input["file_path"]?.stringValue ?? input["notebook_path"]?.stringValue
        let file = path.map { ($0 as NSString).lastPathComponent }
        switch call.name {
        case "Edit":
            title = "Edit \(file ?? "file")"; target = path
            diff = Self.diff(old: input["old_string"]?.stringValue ?? "", new: input["new_string"]?.stringValue ?? "")
        case "MultiEdit":
            title = "Edit \(file ?? "file")"; target = path
            diff = (input["edits"]?.arrayValue ?? []).flatMap {
                Self.diff(old: $0["old_string"]?.stringValue ?? "", new: $0["new_string"]?.stringValue ?? "")
            }
        case "Write":
            title = "Write \(file ?? "file")"; target = path
            diff = Self.lines(input["content"]?.stringValue ?? "").map { DiffLine(kind: .added, text: $0) }
        case "NotebookEdit":
            title = "Edit \(file ?? "notebook")"; target = path
            diff = Self.lines(input["new_source"]?.stringValue ?? "").map { DiffLine(kind: .added, text: $0) }
        case "Bash":
            title = "Bash"; target = input["command"]?.stringValue; diff = []
        case "AskUserQuestion":
            let questions = (input["questions"]?.arrayValue ?? []).compactMap { $0["question"]?.stringValue }
            title = questions.count == 1 ? questions[0] : questions.isEmpty ? "Question" : "\(questions.count) questions"
            target = nil; diff = []
        case "ExitPlanMode":
            title = Self.planTitle(input["plan"]?.stringValue ?? ""); target = nil; diff = []
        default:
            title = file.map { "\(call.name) \($0)" } ?? call.name
            target = path ?? input["pattern"]?.stringValue ?? input["url"]?.stringValue
            diff = []
        }
    }

    /// "Plan: …" from the plan's first heading; "Plan" without one.
    static func planTitle(_ plan: String) -> String {
        guard let heading = plan.split(separator: "\n").first(where: { $0.hasPrefix("#") }) else { return "Plan" }
        let text = heading.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return "Plan" }
        return text.lowercased().hasPrefix("plan") ? text : "Plan: \(text)"
    }

    static let deniedPrefix = "The user doesn't want to proceed with this tool use."
    static let notePrefix = "the user said:\n"

    /// The note typed with a deny, up to Claude Code's own "Note:" paragraph.
    static func denyNote(_ text: String) -> String? {
        guard let start = text.range(of: notePrefix) else { return nil }
        var note = String(text[start.upperBound...])
        if let end = note.range(of: "\n\nNote: ") { note = String(note[..<end.lowerBound]) }
        note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? nil : note
    }

    /// Calls about you rather than Claude's own work: its questions, its plans, and any call you denied.
    /// They stay in the chat when Settings hides tool calls.
    public static func involvesYou(_ call: ToolCall) -> Bool {
        call.name == "AskUserQuestion" || call.name == "ExitPlanMode" || outcome(call) != nil
    }

    static func outcome(_ call: ToolCall) -> String? {
        guard let result = call.result else { return nil }
        let denied = result.isError && result.text.hasPrefix(deniedPrefix)
        let note = denied ? denyNote(result.text) : nil
        switch call.name {
        case "AskUserQuestion":
            if denied { return note.map { "Skipped: \($0)" } ?? "Skipped" }
            let questions = (call.input["questions"]?.arrayValue ?? []).compactMap { $0["question"]?.stringValue }
            let pairs = answers(result.text, questions: questions)
            return pairs.isEmpty ? nil : pairs.map { "\($0.question) → \($0.answer)" }.joined(separator: "\n")
        case "ExitPlanMode":
            if denied { return note.map { "Feedback: \($0)" } ?? "Not approved" }
            return result.text.hasPrefix("User has approved") ? "Approved" : nil
        default:
            guard denied else { return nil }
            return note.map { "Denied: \($0)" } ?? "Denied"
        }
    }

    /// `"Which colour?"="Red", "Which toppings?"="Ham, Mushroom"` from Claude Code's answer result ("The user
    /// answered: …", "Your questions have been answered: …"). Found by the call's own questions, which may hold
    /// quotes; by pattern when none match.
    static func answers(_ text: String, questions: [String]) -> [(question: String, answer: String)] {
        let marks = questions.compactMap { q in text.range(of: "\"\(q)\"=\"").map { (q, $0) } }
            .sorted { $0.1.lowerBound < $1.1.lowerBound }
        guard !marks.isEmpty else { return answers(text) }
        return marks.enumerated().map { i, mark in
            let rest = text[mark.1.upperBound...]
            let end: String.Index
            if i + 1 < marks.count { end = marks[i + 1].1.lowerBound }
            else { end = rest.range(of: "\". ")?.lowerBound ?? rest.lastIndex(of: "\"") ?? rest.endIndex }
            var answer = String(text[mark.1.upperBound..<end])
            if i + 1 < marks.count, answer.hasSuffix("\", ") { answer.removeLast(3) }
            return (mark.0, answer)
        }
    }

    static func answers(_ text: String) -> [(question: String, answer: String)] {
        guard let regex = try? NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)"="((?:[^"\\]|\\.)*)""#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)))
        }
    }

    /// The file a file tool worked on, for the preview: Read (at its `offset`), Write, Edit, MultiEdit, NotebookEdit.
    public static func fileRef(_ call: ToolCall) -> FileRef? {
        guard ["Read", "Write", "Edit", "MultiEdit", "NotebookEdit"].contains(call.name),
              let path = call.input["file_path"]?.stringValue ?? call.input["notebook_path"]?.stringValue,
              !path.isEmpty else { return nil }
        let offset = call.input["offset"]?.int64Value.map(Int.init)
        return FileRef(path: path, line: call.name == "Read" ? offset.flatMap { $0 > 0 ? $0 : nil } : nil)
    }

    /// Line diff with shared leading/trailing lines as context. Enough for edit previews; not a full LCS.
    static func diff(old: String, new: String) -> [DiffLine] {
        let a = lines(old), b = lines(new)
        var prefix = 0
        while prefix < min(a.count, b.count), a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(a.count, b.count) - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        return a[..<prefix].map { DiffLine(kind: .context, text: $0) }
            + a[prefix..<(a.count - suffix)].map { DiffLine(kind: .removed, text: $0) }
            + b[prefix..<(b.count - suffix)].map { DiffLine(kind: .added, text: $0) }
            + a[(a.count - suffix)...].map { DiffLine(kind: .context, text: $0) }
    }

    /// The lines of `s`. A final newline ends the last line; it doesn't start an empty one (a file written with
    /// "hi\n" is one line, not "+2" with a blank "+").
    static func lines(_ s: String) -> [String] {
        var parts = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}

/// Where a tool call stands, as a row shows it.
public enum ToolState: Equatable, Sendable {
    case running, waitingForYou, noResult, failed, done

    /// A call with no result is running while the agent works, waiting while it is the request the blocked
    /// agent asks about (`awaitingApproval`), and otherwise was interrupted or denied. A call whose command still
    /// runs in the background (`inBackground`, from `BackgroundCommands.runningToolIDs`) is running despite its result.
    public init(_ call: ToolCall, agentWorking: Bool, awaitingApproval: Bool = false, inBackground: Bool = false) {
        if inBackground, call.result?.isError == false { self = .running }
        else if let result = call.result { self = result.isError ? .failed : .done }
        else if awaitingApproval { self = .waitingForYou }
        else { self = agentWorking ? .running : .noResult }
    }

    /// The state in words, for VoiceOver.
    public var spoken: String {
        switch self {
        case .running: "Running"
        case .waitingForYou: "Waiting for you"
        case .noResult: "No result"
        case .failed: "Failed"
        case .done: "Done"
        }
    }
}

extension ToolSummary {
    /// "Done", "Failed", "Running", "Waiting for you" or "No result": a tool call's state in words, for VoiceOver.
    public static func spokenState(_ call: ToolCall, agentWorking: Bool, awaitingApproval: Bool = false) -> String {
        ToolState(call, agentWorking: agentWorking, awaitingApproval: awaitingApproval).spoken
    }

    /// "Diff, 1 line removed, 18 added", read instead of one element per line.
    public static func spokenDiff(_ lines: [DiffLine]) -> String {
        let removed = lines.count(where: { $0.kind == .removed })
        let added = lines.count(where: { $0.kind == .added })
        return "Diff, \(removed) line\(removed == 1 ? "" : "s") removed, \(added) added"
    }
}
