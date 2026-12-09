import Foundation

/// A message sent from the phone while Claude works waits in Claude Code's queue. Edit pulls it back with Up.
/// Send now does the same, then interrupts the turn and sends it as a new message: no key that could
/// answer a prompt (ctrl+enter on an approval picker would approve). Every key goes only after a fresh read.
public enum QueueEdit {
    public static let readInterval: Duration = .milliseconds(500)
    /// hc presses keys after ~3 s of quiet, so a press can show only after several reads.
    public static let maxReads = 12
    /// Rounds of clearing the Mac's input, each after the screen changed from the last.
    public static let maxClears = 3
    /// After Up pulled the queue's text: transcript re-reads looking for it delivered (Up then recalled history).
    public static let deliveryChecks = 3
    public static let deliveryInterval: Duration = .seconds(1)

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

    /// More queued on screen than the phone sent: Up would pull the Mac's own messages too.
    public static func queuedOnMacToo(screen: ClaudeScreen, phoneQueued: Int) -> Bool {
        screen.queuedCount > phoneQueued
    }

    /// What Up brought into the input.
    public enum Pulled: Equatable, Sendable {
        /// The phone's queued messages (envelopes stripped), as read.
        case queue(String)
        /// The last prompt: Up recalled history, so the queue was already taken.
        case history
        /// Something else: not ours to clear.
        case unknown
        case nothing
    }

    /// `queued`: the queued messages as sent, in order. `history`: the newest user message in the transcript.
    /// Compared without whitespace: a long line wraps on screen.
    public static func classify(input: String?, queued: [String], history: String?) -> Pulled {
        guard let input, !input.isEmpty else { return .nothing }
        let text = HarnessTags.stripEnvelopes(input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .nothing }
        let key = squash(text)
        if !queued.isEmpty, key == squash(queued.map(HarnessTags.stripEnvelopes).joined(separator: "\n")) { return .queue(text) }
        if let history, key == squash(HarnessTags.stripEnvelopes(history)) { return .history }
        return .unknown
    }

    static func squash(_ s: String) -> String { String(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.map(Character.init)) }

    public static func merge(queued: String, draft: String) -> String {
        draft.isEmpty ? queued : queued + "\n" + draft
    }
}

/// A terminal's status from `terminal.get`: a key is pressed only while it still matches the read it follows.
public struct LiveStatus: Equatable, Sendable {
    public var state: String?
    public var statusMs: UInt64?
    public init(state: String?, statusMs: UInt64?) { self.state = state; self.statusMs = statusMs }
    public init(terminal t: JSONValue) {
        state = t["status"]?["state"]?.stringValue
        statusMs = t["status_ms"]?.int64Value.flatMap { $0 >= 0 ? UInt64($0) : nil }
    }
    public var isBlocked: Bool { state.map { AgentStatus(state: $0).phase == .blocked } ?? false }
    /// Both parts present: without them a change can't be told.
    public var isKnown: Bool { state != nil && statusMs != nil }

    /// This (a fresh `terminal.get` right before a key) allows the key after a read that saw `read`: both known,
    /// not blocked, and unchanged (state and `status_ms`).
    public func canPress(since read: LiveStatus) -> Bool {
        isKnown && read.isKnown && !isBlocked && self == read
    }

    /// Idle or done: nothing is running that could open a prompt before hc presses (it waits ~3 s of quiet).
    public var isSettled: Bool {
        switch state.map({ AgentStatus(state: $0).phase }) {
        case .idle?, .done?: true
        default: false
        }
    }

    /// `canPress(since:)`, and a key that could answer a prompt (`KeyCombo.answersPrompt`) only while settled:
    /// pressed while Claude works, it may land on a permission prompt that opens meanwhile (Enter approves).
    public func allows(_ combo: KeyCombo, since read: LiveStatus) -> Bool {
        canPress(since: read) && (!combo.answersPrompt || isSettled)
    }

    /// The Terminal screen's rule (this is a fresh `terminal.get`): the raw screen is the escape hatch, so a key
    /// that could answer a prompt goes unless the agent is working (a prompt may open before hc presses), or
    /// blocked on a prompt the screen on display (read while the store showed `seen`) doesn't show yet.
    /// No agent status: a shell, no prompt to answer.
    public func allowsOnScreen(_ combo: KeyCombo, seen: LiveStatus?) -> Bool {
        guard combo.answersPrompt, let state else { return true }
        switch AgentStatus(state: state).phase {
        case .working: return false
        case .blocked: return isKnown && seen == self
        default: return true
        }
    }

    /// The Terminal screen's rule for a typed line (`terminal.send`: text, then Enter): Enter's rule with no
    /// screen counting as seen, so never into a prompt, even one on display (the line's first character could pick
    /// an option, and Enter approves), and not while the agent works (one may open before hc presses).
    /// No agent status: a shell, so it goes.
    public var allowsLineOnScreen: Bool { allowsOnScreen(KeyCombo(.enter), seen: nil) }
}

extension LiveStatus {
    /// The status as the phone shows it (the store's copy). A key is bound to this: `terminal.get` must still match.
    public init(stored t: Terminal?) { self.init(state: t?.status?.state, statusMs: t?.statusMs) }
}
