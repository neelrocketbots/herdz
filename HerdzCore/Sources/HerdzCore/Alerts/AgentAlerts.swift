/// What a banner watches per Claude agent.
public struct AlertWatch: Equatable, Sendable {
    public var state: String?
    public var turn: UInt64
    public init(state: String?, turn: UInt64) { self.state = state; self.turn = turn }
    var phase: AgentStatus.Phase? { state.map { AgentStatus(state: $0).phase } }
}

public enum AgentAlert: Equatable, Sendable {
    case blocked(String)
    case finished(String)
    public var address: String {
        switch self {
        case .blocked(let a), .finished(let a): a
        }
    }
}

public enum AgentAlerts {
    /// Claude agents only, by address.
    public static func snapshot(_ terminals: [Terminal]) -> [String: AlertWatch] {
        Dictionary(terminals.filter(\.isClaudeAgent).map { ($0.address, AlertWatch(state: $0.status?.state, turn: $0.turn)) },
                   uniquingKeysWith: { a, _ in a })
    }

    /// Agents that became blocked, or finished a turn (working to done or idle), from `old` to `new`.
    /// Not `excluding` (the chat on screen) and not terminals `old` didn't have. Blocked first, then by address.
    public static func changes(from old: [String: AlertWatch], to new: [String: AlertWatch], excluding: String?) -> [AgentAlert] {
        var blocked: [AgentAlert] = []
        var finished: [AgentAlert] = []
        for (address, now) in new.sorted(by: { $0.key < $1.key }) where address != excluding {
            guard let before = old[address] else { continue }
            if now.phase == .blocked, before.phase != .blocked {
                blocked.append(.blocked(address))
            } else if now.phase == .done || now.phase == .idle,
                      before.phase == .working || now.turn > before.turn {
                // A turn ran since `old` and the agent is not working: finished, even if the working state
                // was coalesced away between two observations.
                finished.append(.finished(address))
            }
        }
        return blocked + finished
    }
}
