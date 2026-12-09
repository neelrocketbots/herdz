import Foundation

/// A permission prompt whose call Claude Code hasn't written to the transcript yet, so `ApprovalTarget` can't name it.
///
/// Task 10 (claude 2.1.339): an assistant message holding parallel `tool_use`s is written only once the whole batch
/// is answered, so the first call's prompt blocks with no open call anywhere. Such a prompt is bound to hc's status
/// and to the screen instead of to a call, and only when all of these hold:
/// - hc's `kind` is `permission` and its msg is `approve <Tool>: <detail>` with a detail (`approve plan` never);
/// - no call is open in the main transcript or in any unfinished subagent's (`noOpenCall`): an open call keeps the
///   usual rules, under which an ambiguous prompt stays unanswerable;
/// - the screen is the untouched standard prompt (`isStandardPrompt`): the cursor on row 1, row 1 exactly `Yes`,
///   a row exactly `No`, and the detail in the prompt block (`isShown(on:)`).
/// The card binds the call to the prompt block it shows (`bound(to:)`, `block`): every later screen must show that
/// same block, whitespace aside. The stamp alone can't tell two prompts apart while hc lags (`approve Bash: ls` with the
/// old `status_ms` over a block that reads `ls && rm -rf build`), nor can a detail that is only a prefix.
/// Every key re-checks all of it (`AgentActions.approve`, `answer`). Once the batch is answered, Claude Code writes the
/// message and the transcript catches up by itself.
public struct UnwrittenCall: Equatable, Sendable {
    /// As the msg names it (`Write`, `Bash`, `Update`).
    public var tool: String
    /// As the msg gives it: whitespace collapsed, a trailing `…` / `...` stripped. Never empty.
    public var detail: String
    /// The msg cut the detail short (it ended in `…`): only the start of what the screen shows is known.
    public var isTruncated: Bool
    /// The prompt block the card showed (`PromptScreen.promptBlock`), each line whitespace-collapsed, blank lines
    /// dropped. Empty until `bound(to:)`: an unbound call is shown on no screen.
    public var block: [String] = []

    public init?(statusKind: String?, msg: String?) {
        guard statusKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "permission",
              PromptKind.classify(statusKind: statusKind, msg: msg, tool: nil) == .permission,
              let prompt = ApprovalTarget.Prompt(msg), !prompt.detail.isEmpty else { return nil }
        tool = prompt.tool
        detail = prompt.detail
        let trimmed = msg?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        isTruncated = trimmed.hasSuffix("…") || trimmed.hasSuffix("...")
    }

    /// This call bound to `screen`'s prompt block, as the card shows it.
    public func bound(to screen: PromptScreen) -> UnwrittenCall {
        var call = self
        call.block = Self.normalised(screen.promptBlock)
        return call
    }

    /// Whether `msg` is the message this call came from (its tool, detail and truncation; the block aside).
    public func isFor(msg: String?) -> Bool {
        guard var fresh = UnwrittenCall(statusKind: "permission", msg: msg) else { return false }
        fresh.block = block
        return fresh == self
    }

    static func normalised(_ lines: [String]) -> [String] {
        lines.map(ScreenText.collapseWhitespace).filter { !$0.isEmpty }
    }

    /// True when no call is open where Herdie could read one: the main transcript and every unfinished subagent's.
    public static func noOpenCall(main: Transcript, subagents: [SubagentState]) -> Bool {
        main.openToolCalls.isEmpty
            && subagents.allSatisfy { $0.phase == .done || ($0.transcript?.openToolCalls.isEmpty ?? true) }
    }

    /// The untouched standard permission prompt for this call: row 1 exactly `Yes` (no checkbox), a row exactly `No`,
    /// the detail in the prompt block, and, with `cursorOnYes`, the cursor on row 1.
    public func isStandardPrompt(_ screen: PromptScreen, cursorOnYes: Bool) -> Bool {
        guard let yes = screen.row(1), yes.label == "Yes", yes.checked == nil, screen.noRow != nil else { return false }
        if cursorOnYes, screen.highlighted != 1 { return false }
        return isShown(on: screen)
    }

    /// The screen shows the block the card showed (`block`, non-empty, whitespace aside), and the detail is in it.
    public func isShown(on screen: PromptScreen) -> Bool {
        !block.isEmpty && Self.normalised(screen.promptBlock) == block && detailShown(on: screen)
    }

    /// The detail is in the prompt block (`PromptScreen.promptBlock`), whitespace collapsed, either:
    /// - starting a line: the text from that line on begins with the detail, and unless the msg cut it short, ends
    ///   there or at a space (`rm a` is not `rm ab`);
    /// - for a path, as a whole line that is the path's tail from a `/` (`p2.txt`, `src/p2.txt`): the screen shows
    ///   files relative to the working folder.
    /// Loose on its own (a prefix, a one-letter tail): `isShown` adds the block binding.
    func detailShown(on screen: PromptScreen) -> Bool {
        let block = screen.promptBlock.map(ScreenText.collapseWhitespace)
        for i in block.indices where !block[i].isEmpty {
            let text = ScreenText.collapseWhitespace(block[i...].joined(separator: " "))
            guard text.hasPrefix(detail) else { continue }
            let rest = text.dropFirst(detail.count)
            if isTruncated || rest.isEmpty || rest.first == " " { return true }
        }
        guard detail.hasPrefix("/") || detail.hasPrefix("~/") else { return false }
        return block.contains { line in
            !line.isEmpty && !line.hasPrefix("/") && !line.contains(" ") && detail.hasSuffix("/" + line)
        }
    }
}

/// What a fresh read of the transcripts says about the live prompt's call, for the re-check before keys go.
public enum LiveCall: Equatable, Sendable {
    /// The one call the prompt is for (`ApprovalTarget.resolve`).
    case named(String)
    /// No call open anywhere Herdie can read (`UnwrittenCall.noOpenCall`): the prompt's call isn't written yet.
    case noneOpen
    /// Open calls, none of them named for sure.
    case unknown

    public init(target: ApprovalTarget?, main: Transcript, subagents: [SubagentState]) {
        if let target { self = .named(target.call.id) }
        else if UnwrittenCall.noOpenCall(main: main, subagents: subagents) { self = .noneOpen }
        else { self = .unknown }
    }
}
