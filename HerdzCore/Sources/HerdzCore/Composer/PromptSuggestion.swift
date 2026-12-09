import Foundation

/// Claude Code's ghost-text prompt suggestion, read off the Mac's input box after a turn ends. Plain text on
/// screen, so it is told from typing only by behaviour: empty first, then the same single line twice.
public enum PromptSuggestion {
    /// Pauses before each read, so reads land 0.3 s, 2 s and 3.5 s after the turn ended (the ghost shows 0.8 to 1.3 s
    /// in), then 5.5 s and 8 s for one that comes late. The reads stop once `pick` has one.
    public static let reads: [Duration] = [.milliseconds(300), .milliseconds(1700), .milliseconds(1500), .milliseconds(2000), .milliseconds(2500)]
    public static let requireEmptyFirst = true
    public static let maxLength = 300

    /// The inputs seen at each read (nil: no input box).
    public static func pick(_ inputs: [String?]) -> String? {
        let candidates: [String?] = inputs.map { input in
            guard let t = input?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !t.isEmpty, !t.contains("\n"), t.count <= maxLength else { return nil }
            return t
        }
        if requireEmptyFirst, inputs.first != .some("") { return nil }
        guard candidates.count >= 3 else { return nil }
        // The ghost appears whole in an empty box: the read before the pair must be empty, so text that grew there
        // (typing on the Mac) never counts, however long it then sits.
        for i in 1..<(candidates.count - 1) {
            if let c = candidates[i], candidates[i + 1] == c, inputs[i - 1] == "" { return c }
        }
        return nil
    }
}
