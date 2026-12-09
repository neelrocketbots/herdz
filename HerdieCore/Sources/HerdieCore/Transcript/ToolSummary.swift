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

    /// `includeDiff: false` skips building the diff (it splits whole files): for a collapsed chat row.
    public init(_ call: ToolCall, includeDiff: Bool = true) {
        self.init(full: call)
        if !includeDiff { diff = [] }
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
        default:
            title = file.map { "\(call.name) \($0)" } ?? call.name
            target = path ?? input["pattern"]?.stringValue ?? input["url"]?.stringValue
            diff = []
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
