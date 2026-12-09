import Foundation

/// One icon set for agent, pane and tool-call state, so every screen draws a state the same way.
/// `working` is drawn as a spinner where it can move; `symbol` is its still form.
public enum StateSymbol: Equatable, Sendable {
    case needsYou, working, done, failed, stopped, exited

    public var symbol: String {
        switch self {
        case .needsYou: "hand.raised.fill"
        case .working: "progress.indicator"
        case .done: "checkmark.circle"
        case .failed: "xmark.circle"
        // Not minus.circle: that reads as Remove.
        case .stopped: "stop.circle"
        case .exited: "power"
        }
    }

    public var spoken: String {
        switch self {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .exited: "Exited"
        }
    }

    public init(_ tool: ToolState) {
        switch tool {
        case .running: self = .working
        case .waitingForYou: self = .needsYou
        case .noResult: self = .stopped
        case .failed: self = .failed
        case .done: self = .done
        }
    }

    /// A terminal's state: exited when not live; nil when idle or unknown (nothing to show).
    public init?(_ terminal: Terminal) {
        guard terminal.isLive else { self = .exited; return }
        switch terminal.status?.phase {
        case .blocked: self = .needsYou
        case .working: self = .working
        case .done: self = .done
        case .error: self = .failed
        default: return nil
        }
    }
}
