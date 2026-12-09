import Foundation

public enum ActionError: Error, Equatable, Sendable {
    case blocked, finished, notFound, promptChanged, unavailable, offline, other(String)

    public var message: String {
        switch self {
        case .blocked: "Waiting for approval."
        case .finished: "This agent has exited."
        case .notFound: "This agent is gone."
        case .promptChanged: "This prompt changed. Showing the latest."
        case .unavailable: "Herdr can't reach this agent right now."
        case .offline: "Not connected to your Mac. Reconnecting…"
        case .other(let detail): detail
        }
    }

    /// Copy for failures with no user-facing text of their own.
    public static let genericMessage = "Something went wrong. Try again."

    static func from(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let action = error as? ActionError { return action }
        guard let hc = error as? HCError else { return ActionError.other(genericMessage) }
        switch hc {
        // The channel to the Mac closed: the link is down, not the agent.
        case .closed: return ActionError.offline
        case .exited: return ActionError.unavailable
        case .malformed: return ActionError.other(genericMessage)
        case .rpc(_, let message, let kind, _):
            switch kind {
            case "blocked": return ActionError.blocked
            case "finished": return ActionError.finished
            case "not_found": return ActionError.notFound
            case "unavailable": return ActionError.unavailable
            default: return ActionError.other(message)
            }
        }
    }
}

/// Everything the Chat and Approve screens can do to an agent. Views call these, never hc.
public struct AgentActions: Sendable {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    /// Whether Claude went working within a few seconds (hc's `started`); nil when hc can't tell.
    /// False after an idle send can mean a dialog took the text.
    @discardableResult
    public func reply(terminal: String, text: String) async throws -> Bool? {
        do {
            let r = try await client.call("terminal.send", ["terminal": .string(terminal), "text": .string(text)])
            if case .bool(let started)? = r["started"] { return started }
            return nil
        } catch { throw ActionError.from(error) }
    }

    public func stop(terminal: String) async throws -> String {
        do {
            let r = try await client.call("terminal.interrupt", ["terminal": .string(terminal)])
            return r["outcome"]?.stringValue ?? "unknown"
        } catch { throw ActionError.from(error) }
    }

    /// Answers a permission prompt, but only the one the user saw.
    ///
    /// 1. `terminal.get`: the terminal must be blocked on a permission prompt. With an expected call, its
    ///    `status_ms` and message must be exactly `expected.prompt` (the prompt the sheet showed).
    /// 2. `currentPending(live)`: the caller re-reads its transcripts and names the call for that live
    ///    prompt; it must be `expected.toolUseID`.
    /// 3. `terminal.get` again, immediately before `terminal.keys`, with the same checks as 1.
    ///
    /// Anything else throws `.promptChanged` and types nothing. A nil `expected.toolUseID` allows only
    /// `.no`, with only the blocked check, unless `expected.unwritten` binds the answer to the screen instead
    /// (`approveUnwritten`). A race remains: hc has no atomic guard for keys, so the prompt
    /// can still change between the last get and the keys.
    public func approve(
        terminal: String,
        decision: ApprovalDecision,
        expected: ApprovalExpectation,
        currentPending: @Sendable (PromptStamp) async throws -> LiveCall
    ) async throws {
        if let call = expected.unwritten {
            return try await approveUnwritten(terminal: terminal, decision: decision, call: call, expected: expected,
                                              currentPending: currentPending)
        }
        if expected.toolUseID == nil, decision != .no { throw ActionError.promptChanged }
        // A named call is bound to the prompt it was shown for: without that stamp, nothing goes.
        if expected.toolUseID != nil, expected.prompt == nil { throw ActionError.promptChanged }
        let stamp = expected.toolUseID == nil ? nil : expected.prompt
        let live = try await blockedPrompt(terminal: terminal, kind: "permission", stamp: stamp)
        if let id = expected.toolUseID {
            let pending: LiveCall
            do { pending = try await currentPending(live) } catch { throw ActionError.from(error) }
            guard pending == .named(id) else { throw ActionError.promptChanged }
            _ = try await blockedPrompt(terminal: terminal, kind: "permission", stamp: stamp)
        }
        var keys = ApprovalKeys.keys(for: decision)
        if decision == .yes {
            // The digit for a one-time yes comes from the labels on screen: `1` is not always it (on a plan
            // prompt it switches the session to auto mode).
            let screen: String
            do { screen = try await TerminalFooter.read(terminal: terminal, client: client) } catch { throw ActionError.from(error) }
            guard let key = PromptScreen.allowOnceKey(screen) else { throw ActionError.other(Self.answerInTerminal) }
            keys = [key]
        }
        do {
            _ = try await client.call("terminal.keys", [
                "terminal": .string(terminal),
                "keys": .array(keys.map(JSONValue.string)),
            ])
        } catch { throw ActionError.from(error) }
    }

    /// Answers a permission prompt whose call isn't written yet (`UnwrittenCall`), bound to the status and the screen:
    /// 1. `expected.prompt` is set and its msg is `call`'s (and `call` carries the block the card showed); `terminal.get` says blocked on exactly that prompt, with hc's
    ///    `kind` present and `permission`;
    /// 2. `currentPending(live)` re-reads the transcripts and still finds no open call (`.noneOpen`);
    /// 3. a fresh screen is the standard prompt for `call` and shows the very block the card showed (`isStandardPrompt`;
    ///    the cursor on row 1 for Allow);
    /// 4. `terminal.get` again, as in 1, then the key: Allow's digit from that screen (`allowOnceKey`), Deny's Esc.
    /// Anything else throws `.promptChanged` and types nothing.
    func approveUnwritten(terminal: String, decision: ApprovalDecision, call: UnwrittenCall, expected: ApprovalExpectation,
                          currentPending: @Sendable (PromptStamp) async throws -> LiveCall) async throws {
        guard expected.toolUseID == nil, let stamp = expected.prompt, !call.block.isEmpty, call.isFor(msg: stamp.msg)
        else { throw ActionError.promptChanged }
        let live = try await blockedPrompt(terminal: terminal, kind: "permission", stamp: stamp, kindRequired: true)
        try await requireNoneOpen(live, currentPending)
        let text: String
        do { text = try await TerminalFooter.read(terminal: terminal, client: client) } catch { throw ActionError.from(error) }
        guard call.isStandardPrompt(PromptScreen.parse(text), cursorOnYes: decision == .yes) else { throw ActionError.promptChanged }
        var keys = ApprovalKeys.keys(for: decision)
        if decision == .yes {
            guard let key = PromptScreen.allowOnceKey(text) else { throw ActionError.promptChanged }
            keys = [key]
        }
        _ = try await blockedPrompt(terminal: terminal, kind: "permission", stamp: stamp, kindRequired: true)
        do {
            _ = try await client.call("terminal.keys", [
                "terminal": .string(terminal),
                "keys": .array(keys.map(JSONValue.string)),
            ])
        } catch { throw ActionError.from(error) }
    }

    /// The re-check for a call-less prompt: the transcripts, read again, still have no open call.
    func requireNoneOpen(_ live: PromptStamp, _ currentPending: @Sendable (PromptStamp) async throws -> LiveCall) async throws {
        let pending: LiveCall
        do { pending = try await currentPending(live) } catch { throw ActionError.from(error) }
        guard pending == .noneOpen else { throw ActionError.promptChanged }
    }

    /// When the prompt on screen has no plain one-time Yes.
    public static let answerInTerminal = "This prompt has no plain Yes. Answer it in the terminal."

    /// The live prompt from `terminal.get`; throws `.promptChanged` unless the terminal is blocked, on a `kind`
    /// prompt (when both `kind` and hc's are known: older hc may not send it; with `kindRequired`, hc must send it),
    /// and, with a `stamp`, exactly that one.
    func blockedPrompt(terminal: String, kind: String?, stamp: PromptStamp?, kindRequired: Bool = false) async throws -> PromptStamp {
        let t: JSONValue
        do { t = try await client.call("terminal.get", ["terminal": .string(terminal)]) } catch { throw ActionError.from(error) }
        guard t["status"]?["state"]?.stringValue == "blocked" else { throw ActionError.promptChanged }
        if let kind, let live = t["status"]?["kind"]?.stringValue, live != kind { throw ActionError.promptChanged }
        if kindRequired, kind == nil || t["status"]?["kind"]?.stringValue != kind { throw ActionError.promptChanged }
        let live = PromptStamp(terminal: t)
        if let stamp, live != stamp { throw ActionError.promptChanged }
        return live
    }
}

/// Which blocked prompt this is: the terminal's `status_ms` and status message. A new prompt changes
/// `status_ms` (and usually the message), so an answer can be bound to the prompt the user saw.
public struct PromptStamp: Equatable, Sendable {
    public var statusMs: UInt64?
    public var msg: String?
    public init(statusMs: UInt64?, msg: String?) { self.statusMs = statusMs; self.msg = msg }

    /// From a `terminal.get` result.
    public init(terminal t: JSONValue) {
        statusMs = t["status_ms"]?.int64Value.flatMap { $0 >= 0 ? UInt64($0) : nil }
        msg = t["status"]?["msg"]?.stringValue
    }

    /// The prompt of a blocked terminal; nil while it isn't blocked.
    public init?(blocked terminal: Terminal?) {
        guard let terminal, terminal.status?.phase == .blocked else { return nil }
        self.init(statusMs: terminal.statusMs, msg: terminal.status?.msg)
    }
}

/// What an answer is for: the call the sheet named, and the prompt it was shown for.
public struct ApprovalExpectation: Equatable, Sendable {
    public var toolUseID: String?
    public var prompt: PromptStamp?
    /// No call is named: the card was bound to this call-less prompt and its screen (`UnwrittenCall`).
    /// Only with a nil `toolUseID`.
    public var unwritten: UnwrittenCall?
    public init(toolUseID: String?, prompt: PromptStamp?, unwritten: UnwrittenCall? = nil) {
        self.toolUseID = toolUseID; self.prompt = prompt; self.unwritten = unwritten
    }
}
