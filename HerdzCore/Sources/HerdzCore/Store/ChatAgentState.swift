/// The parts of a terminal the chat screen shows or reacts to. The chat keeps this as stored state and
/// updates it only when it changes, so frequent status-message events don't re-render the chat.
public struct ChatAgentState: Equatable, Sendable {
    public var exists: Bool
    public var title: String
    /// Claude's session title ("Reply box polish"); "" without one. The chat's name (`AgentNaming`).
    public var sessionTitle: String
    /// `status.state` ("working", "blocked", …); nil without a status.
    public var state: String?
    public var turn: UInt64?
    public var pid: Int32?
    /// The foreground process's directory (file previews and the GitHub origin start here); nil without one.
    public var cwd: String?

    public init(_ terminal: Terminal?) {
        exists = terminal != nil
        title = terminal?.displayName ?? ""
        sessionTitle = terminal?.title ?? ""
        state = terminal?.status?.state
        turn = terminal?.turn
        pid = terminal?.foreground?.pid
        cwd = terminal?.foreground?.cwd
    }

    public var phase: AgentStatus.Phase? { state.map { AgentStatus(state: $0).phase } }
    public var isBlocked: Bool { phase == .blocked }
    public var isWorking: Bool { phase == .working }

    /// The transcript may have changed: a new turn, status or process. A title or cwd change alone doesn't count.
    public func needsRefresh(since old: ChatAgentState) -> Bool {
        turn != old.turn || state != old.state || pid != old.pid
    }

    /// Short status, for VoiceOver on the chat's title.
    public var statusText: String? {
        switch phase {
        case .blocked: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .error: "Error"
        case .idle: "Idle"
        case .other(let s): s
        case nil: nil
        }
    }
}
