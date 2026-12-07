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

    /// Whether a record holds the sent text, whitespace collapsed. Retry checks this first, so a message that did
    /// arrive (changed) isn't sent twice.
    public static func looselyDelivered(_ sent: String, in records: [String]) -> Bool {
        let want = collapse(sent)
        guard !want.isEmpty else { return false }
        return records.contains { collapse($0).contains(want) }
    }

    static func collapse(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
