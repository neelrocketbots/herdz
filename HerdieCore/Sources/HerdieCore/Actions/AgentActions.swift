import Foundation

public enum ActionError: Error, Equatable, Sendable {
    case blocked, finished, notFound, promptChanged, unavailable, other(String)

    public var message: String {
        switch self {
        case .blocked: "Waiting for approval."
        case .finished: "This agent has exited."
        case .notFound: "This agent is gone."
        case .promptChanged: "This prompt changed. Showing the latest."
        case .unavailable: "Herdr can't reach this agent right now."
        case .other(let detail): detail
        }
    }

    static func from(_ error: Error) -> ActionError {
        if let action = error as? ActionError { return action }
        guard let hc = error as? HCError else { return .other(String(describing: error)) }
        switch hc.kind {
        case "blocked": return .blocked
        case "finished": return .finished
        case "not_found": return .notFound
        case "unavailable": return .unavailable
        default:
            if case .rpc(_, let message, _, _) = hc { return .other(message) }
            return .other(String(describing: hc))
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

    /// Re-checks that the terminal is still blocked and `currentPending()` is still `expectedToolUseID`;
    /// otherwise throws `.promptChanged`. A nil `expectedToolUseID` allows only `.no`.
    public func approve(
        terminal: String,
        decision: ApprovalDecision,
        expectedToolUseID: String?,
        currentPending: @Sendable () async throws -> String?
    ) async throws {
        if expectedToolUseID == nil, decision != .no { throw ActionError.promptChanged }
        let status: String?
        do {
            let t = try await client.call("terminal.get", ["terminal": .string(terminal)])
            status = t["status"]?["state"]?.stringValue
        } catch { throw ActionError.from(error) }
        guard status == "blocked" else { throw ActionError.promptChanged }
        do {
            if let expectedToolUseID, try await currentPending() != expectedToolUseID { throw ActionError.promptChanged }
        } catch { throw ActionError.from(error) }
        do {
            _ = try await client.call("terminal.keys", [
                "terminal": .string(terminal),
                "keys": .array(ApprovalKeys.keys(for: decision).map(JSONValue.string)),
            ])
        } catch { throw ActionError.from(error) }
    }
}
