import Foundation

/// An ExitPlanMode prompt: the plan and its rows, found by label on the screen. Digits mean different things per
/// build (`1` turns on auto mode in 2.1.337), so no row is assumed.
///
/// The plan shown is the plan file's (`planFilePath`) when it has been read: that is what the Mac shows and approves.
/// `input.plan` can be stale: Claude may Edit the file and call ExitPlanMode in the same batch, and the call then
/// carries the text from before the Edit. Until the file is read, the input stands in, and either way every answer is
/// bound to the text shown (`binding`): the driver reads the file right before each key and refuses on any change.
public struct PlanPrompt: Equatable, Sendable {
    public static let approveLabel = PromptScreen.planApproveLabel
    public static let autoLabel = "Yes, and use auto mode"
    public static let reviseLabel = "Tell Claude what to change"

    public var markdown: String
    public var path: String?
    /// Longer than Herdie keeps: only its start shows.
    public var isTruncated: Bool
    public var approveRow: Int?
    public var autoRow: Int?
    public var reviseRow: Int?

    /// - Parameter fileText: the plan file as read now; nil while unread (or unreadable).
    public init?(call: ToolCall, screen: PromptScreen?, fileText: String? = nil) {
        guard call.name == "ExitPlanMode", let plan = call.input["plan"]?.stringValue,
              !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        path = call.input["planFilePath"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if path != nil, let fileText, !fileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            markdown = fileText
            isTruncated = false
        } else {
            markdown = plan
            isTruncated = call.input[TranscriptParser.truncatedKey] == .bool(true)
        }
        approveRow = Self.row(Self.approveLabel, in: screen)
        autoRow = Self.row(Self.autoLabel, in: screen)
        reviseRow = Self.row(Self.reviseLabel, in: screen)
    }

    /// What an answer is bound to: the plan file must still read as the text shown. Nil without a plan file (an
    /// older build, which shows `input.plan` itself).
    public var binding: PlanBinding? { path.map { PlanBinding(path: $0, text: markdown) } }

    static func row(_ label: String, in screen: PromptScreen?) -> Int? {
        screen?.rows.first { PromptScreen.labelMatches($0.label, label, prefix: true) }?.number
    }
}

/// The plan file a plan answer is for, and the text the card showed from it.
public struct PlanBinding: Equatable, Sendable {
    public var path: String
    public var text: String
    public init(path: String, text: String) { self.path = path; self.text = text }

    /// The file reads as the text shown: line endings, trailing spaces and blank lines at the ends aside.
    public func matches(_ file: String) -> Bool { Self.normalised(file) == Self.normalised(text) }

    static func normalised(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in String(line.reversed().drop(while: \.isWhitespace).reversed()) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
