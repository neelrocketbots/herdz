import Foundation

/// Whether a send may go, from a screen read just before it. Claude Code's dialogs (`/model`, `/config`, …)
/// leave the status idle, and a send into one presses Enter there, which changes real settings.
public enum SendGate {
    /// A screen read longer than this counts as failed (and the send goes).
    public static let readTimeout: Duration = .seconds(2)
    /// After a `/` send, the dialog it may open is looked for after these pauses (+1 s, then +3 s in all).
    public static let slashChecks: [Duration] = [.seconds(1), .seconds(2)]
    /// After a key, a moment for the screen to redraw before the next read.
    public static let keySettle: Duration = .seconds(1)
    /// Esc at most this often, each after a read that still shows the dialog: Config's first Esc only goes back.
    public static let maxEscapes = 4

    /// Read before sending: while idle (a working send is queued by Claude), or while a dialog is known
    /// (to see it close). Never while blocked: hc refuses that send itself.
    public static func shouldCheck(working: Bool, blocked: Bool, dialogKnown: Bool) -> Bool {
        !blocked && (!working || dialogKnown)
    }

    public enum Verdict: Equatable, Sendable { case send, dialog([String]) }

    /// `.dialog` only when the screen shows no input box and something else; a failed read (nil) or a blank screen sends.
    public static func verdict(screen: String?) -> Verdict {
        guard let screen else { return .send }
        let s = ClaudeScreen.parse(screen)
        if let lines = s.dialog { return .dialog(lines) }
        return .send
    }
}
