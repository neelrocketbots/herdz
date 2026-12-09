import Foundation

/// Whether a send may go, from a screen read just before it. Claude Code's dialogs (`/model`, `/config`, …)
/// leave the status idle, and a send into one presses Enter there, which changes real settings.
public enum SendGate {
    /// A screen read longer than this counts as failed (and the send goes).
    public static let readTimeout: Duration = .seconds(2)
    /// After a `/` send, the dialog it may open is looked for after these pauses (+1 s, then +3 s in all).
    public static let slashChecks: [Duration] = [.seconds(1), .seconds(2)]
    /// After a key, the screen is read every `changePoll` until it differs from before the press, at most
    /// `changeChecks` times (about 4 s). Unchanged by then: the key isn't pressed again.
    public static let changePoll: Duration = .milliseconds(250)
    public static let changeChecks = 16
    /// Esc at most this often, each after a read that still shows the dialog: Config's first Esc only goes back.
    public static let maxEscapes = 4
    /// After a `/` sent from this phone, a dialog is possible for this long (until a read shows the input box).
    public static let slashWindow: Duration = .seconds(60)

    /// Read before sending: while idle (a working send is queued by Claude), while a dialog is known (to see it
    /// close), or after a recent `/` (its dialog may be up whatever the status says). Never while blocked:
    /// hc refuses that send itself.
    public static func shouldCheck(working: Bool, blocked: Bool, dialogKnown: Bool, recentSlash: Bool = false) -> Bool {
        !blocked && (!working || dialogKnown || recentSlash)
    }

    /// A failed or slow read refuses the send (instead of sending) when a dialog is known or likely.
    public static func failsClosed(dialogKnown: Bool, recentSlash: Bool) -> Bool { dialogKnown || recentSlash }

    public enum Verdict: Equatable, Sendable { case send, dialog([String]) }

    /// `.dialog` only when the screen shows no input box and something else; a failed read (nil) or a blank screen sends.
    public static func verdict(screen: String?) -> Verdict {
        guard let screen else { return .send }
        let s = ClaudeScreen.parse(screen)
        if let lines = s.dialog { return .dialog(lines) }
        return .send
    }
}
