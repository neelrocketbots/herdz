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

    public func reply(terminal: String, text: String) async throws {
        do { _ = try await client.call("terminal.send", ["terminal": .string(terminal), "text": .string(text)]) }
        catch { throw ActionError.from(error) }
    }

    public func stop(terminal: String) async throws -> String {
        do {
            let r = try await client.call("terminal.interrupt", ["terminal": .string(terminal)])
            return r["outcome"]?.stringValue ?? "unknown"
        } catch { throw ActionError.from(error) }
    }

    /// Re-checks that `currentPending()` is still `expectedToolUseID` and that the terminal is still
    /// blocked on a permission prompt; otherwise throws `.promptChanged`. A nil `expectedToolUseID`
    /// allows only `.no`, and only the blocked re-check applies.
    ///
    /// The pending check runs first and `terminal.get` immediately before `terminal.keys` to keep the
    /// window small. A race remains: hc has no atomic guard for keys, so the prompt can still change
    /// between the get and the keys.
    public func approve(
        terminal: String,
        decision: ApprovalDecision,
        expectedToolUseID: String?,
        currentPending: @Sendable () async throws -> String?
    ) async throws {
        if expectedToolUseID == nil, decision != .no { throw ActionError.promptChanged }
        if let expectedToolUseID {
            let pending: String?
            do { pending = try await currentPending() } catch { throw ActionError.from(error) }
            guard pending == expectedToolUseID else { throw ActionError.promptChanged }
        }
        let state: String?
        let kind: String?
        do {
            let t = try await client.call("terminal.get", ["terminal": .string(terminal)])
            state = t["status"]?["state"]?.stringValue
            kind = t["status"]?["kind"]?.stringValue
        } catch { throw ActionError.from(error) }
        guard state == "blocked" else { throw ActionError.promptChanged }
        // Older hc may not send `kind`; when present it must be a permission prompt.
        if let kind, kind != "permission" { throw ActionError.promptChanged }
        do {
            _ = try await client.call("terminal.keys", [
                "terminal": .string(terminal),
                "keys": .array(ApprovalKeys.keys(for: decision).map(JSONValue.string)),
            ])
        } catch { throw ActionError.from(error) }
    }
}
