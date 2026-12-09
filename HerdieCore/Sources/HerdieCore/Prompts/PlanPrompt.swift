import Foundation

/// An ExitPlanMode prompt: the plan from the JSONL (the screen cuts and wraps it) and its rows, found by label on the
/// screen. Digits mean different things per build (`1` turns on auto mode in 2.1.337), so no row is assumed.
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

    public init?(call: ToolCall, screen: PromptScreen?) {
        guard call.name == "ExitPlanMode", let plan = call.input["plan"]?.stringValue,
              !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        markdown = plan
        path = call.input["planFilePath"]?.stringValue
        isTruncated = call.input[TranscriptParser.truncatedKey] == .bool(true)
        approveRow = Self.row(Self.approveLabel, in: screen)
        autoRow = Self.row(Self.autoLabel, in: screen)
        reviseRow = Self.row(Self.reviseLabel, in: screen)
    }

    static func row(_ label: String, in screen: PromptScreen?) -> Int? {
        screen?.rows.first { PromptScreen.labelMatches($0.label, label, prefix: true) }?.number
    }
}
