import Foundation

/// Ignores taps on the approve decisions for a moment after they appear or change, so a tap meant for
/// what was under the thumb (Send, the keyboard) can't answer a prompt nobody read.
public struct TapGuard: Equatable, Sendable {
    public static let delay: Duration = .milliseconds(600)
    public let armedAt: ContinuousClock.Instant

    public init(armedAt: ContinuousClock.Instant = .now) { self.armedAt = armedAt }

    public func allows(at now: ContinuousClock.Instant = .now) -> Bool { now - armedAt >= Self.delay }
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
