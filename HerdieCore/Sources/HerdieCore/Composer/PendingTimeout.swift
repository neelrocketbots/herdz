/// A send no transcript record has matched. Usually hc changed the text on the way (rewrapped, trimmed), so the
/// exact match never comes: after a while the bubble says so and offers Retry.
public enum PendingTimeout {
    public static let afterSend: Duration = .seconds(30)
    /// After a turn ends, its records may still be on their way.
    public static let afterIdle: Duration = .seconds(10)

    /// Stale: not queued, Claude not in a turn, `afterSend` since the send, and `afterIdle` since the last turn ended.
    public static func isStale(sentAt: ContinuousClock.Instant, idleSince: ContinuousClock.Instant?, now: ContinuousClock.Instant,
                               queued: Bool, working: Bool, blocked: Bool) -> Bool {
        guard !queued, !working, !blocked, now - sentAt >= afterSend else { return false }
        if let idleSince, now - idleSince < afterIdle { return false }
        return true
    }

    /// Whether a record is this send once hc's `<hc …>` wrapper, image paths and `[Image #n]` placeholders are
    /// dropped and whitespace is collapsed. Equality, not containment ("go" is not in "go on"). Retry checks this
    /// first, so a message that did arrive (changed) isn't sent twice.
    /// A `!` command is compared as recorded (`! cmd`, `SendMatch.recordForm`), and a record the parser cut is
    /// compared by what it kept: a false "arrived" only drops a bubble, a false "not arrived" sends (and runs) it twice.
    public static func looselyDelivered(_ sent: String, paths: [String] = [], in records: [String]) -> Bool {
        let want = AttachmentMessage.normalize(paths.isEmpty ? SendMatch.recordForm(sent) : sent, paths)
        guard !want.isEmpty else { return false }
        return records.contains { record in
            let text = stripWrapper(record)
            if let kept = SendMatch.cutBody(text) {
                let head = AttachmentMessage.normalize(kept, paths)
                return !head.isEmpty && want.hasPrefix(head)
            }
            return AttachmentMessage.normalize(text, paths) == want
        }
    }

    static func stripWrapper(_ s: String) -> String {
        s.replacingOccurrences(of: #"</?hc\b[^>]*>"#, with: " ", options: .regularExpression)
    }
}
