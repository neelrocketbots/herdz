import Foundation

/// Ignores taps on the approve decisions for a moment after they appear or change, so a tap meant for
/// what was under the thumb (Send, the keyboard) can't answer a prompt nobody read.
public struct TapGuard: Equatable, Sendable {
    public static let delay: Duration = .milliseconds(600)
    public let armedAt: ContinuousClock.Instant

    public init(armedAt: ContinuousClock.Instant = .now) { self.armedAt = armedAt }

    public func allows(at now: ContinuousClock.Instant = .now) -> Bool { now - armedAt >= Self.delay }
}

/// Herdr can report `blocked` a moment before Claude Code writes the `tool_use` line. While that may be
/// the case, the chat re-reads every `retryInterval` and the sheet says "Reading the prompt…".
public enum PromptRead {
    public static let retryInterval: Duration = .seconds(1)
    public static let giveUpAfter: Duration = .seconds(10)

    /// True while blocked for less than `giveUpAfter` with no pending request read yet.
    public static func isReading(blockedFor: Duration?, hasPending: Bool) -> Bool {
        guard let blockedFor, !hasPending else { return false }
        return blockedFor < giveUpAfter
    }
}

/// When the approve sheet may present itself.
public enum ApprovalPresentation {
    /// How long after the composer loses focus the user still counts as typing.
    public static let typingGrace: Duration = .seconds(1)

    /// Auto-present only when the user isn't typing: not while the composer has focus, nor just after it
    /// lost it (blocking disables the composer, which drops focus in the same update).
    public static func autoPresents(composerFocused: Bool, focusLostAt: ContinuousClock.Instant?,
                                    now: ContinuousClock.Instant = .now) -> Bool {
        if composerFocused { return false }
        if let focusLostAt, now - focusLostAt < typingGrace { return false }
        return true
    }
}
