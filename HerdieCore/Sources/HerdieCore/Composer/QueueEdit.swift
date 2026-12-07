import Foundation

/// A message sent from the phone while Claude works waits in Claude Code's queue. Edit pulls it back with Up;
/// Send now presses ctrl+enter, which interrupts the running turn. Every key goes only after a fresh read.
public enum QueueEdit {
    /// ctrl+enter sends the queue now. It interrupts the turn (spike: an essay cut mid-sentence).
    public static let sendNowKeys = ["ctrl+enter"]
    public static let readInterval: Duration = .milliseconds(500)
    /// hc presses keys after ~3 s of quiet, so a press can show only after several reads.
    public static let maxReads = 12
    /// Rounds of clearing the Mac's input, each after the screen changed from the last.
    public static let maxClears = 3

    /// ctrl+u deletes the cursor's line, then the newline before it: 2n-1 presses clear n lines (spike).
    /// 2n covers it; an extra press on an empty input does nothing.
    public static func clearKeys(lines: Int) -> [String] { Array(repeating: "ctrl+u", count: 2 * max(1, lines)) }

    /// `clearKeys` for the input as read (wrapped lines count as lines, which only adds presses).
    public static func clearKeys(for input: String) -> [String] {
        clearKeys(lines: input.split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    /// Up pulls the queue into the input only when the input is empty (otherwise it moves the cursor).
    public static func canStart(working: Bool, screen: ClaudeScreen) -> Bool {
        working && screen.hasQueue && screen.input == ""
    }

    /// With text in the Mac's input, ctrl+enter would act on that draft too.
    public static func canSendNow(working: Bool, screen: ClaudeScreen) -> Bool {
        working && screen.hasQueue && screen.input == ""
    }

    public enum Outcome: Equatable, Sendable { case edit(String), alreadySent, nothing }

    /// What Up brought into the input. `stillWorking` false: the turn ended, so the queue went and Up recalled
    /// history. `delivered`: the transcript shows the message, so the same.
    public static func outcome(input: String?, stillWorking: Bool, delivered: Bool) -> Outcome {
        guard let input, !input.isEmpty else { return .nothing }
        if !stillWorking || delivered { return .alreadySent }
        let text = HarnessTags.stripEnvelopes(input).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .nothing : .edit(text)
    }

    public static func merge(queued: String, draft: String) -> String {
        draft.isEmpty ? queued : queued + "\n" + draft
    }
}
