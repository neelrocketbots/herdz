/// The Checking screen's four steps, and which one a failure belongs to.
public enum CheckStep: Int, CaseIterable, Sendable {
    case ssh, herdr, connected, sessions
}

public enum CheckState: Equatable, Sendable {
    case pending, checking, done, failed

    /// For VoiceOver: the icon alone says nothing.
    public var spoken: String {
        switch self {
        case .pending: "Not started"
        case .checking: "Checking"
        case .done: "Done"
        case .failed: "Failed"
        }
    }
}

public enum OnboardingCheck {
    /// The step a connection error stops at.
    public static func failedStep(for error: ConnectionError) -> CheckStep {
        switch error {
        case .hcNotFound, .hcTooOld: .herdr
        case .other: .connected
        case .unreachable, .localNetworkBlocked, .authRefused, .remoteLoginOff, .hostKeyChanged, .keyUnavailable: .ssh
        }
    }

    /// One step's state. `finished`: the probe succeeded. `hostPinned`: SSH got as far as the host key.
    public static func state(of step: CheckStep, finished: Bool, running: Bool, failure: ConnectionError?, hostPinned: Bool) -> CheckState {
        if finished { return .done }
        if let failure {
            let failed = failedStep(for: failure)
            if step == failed { return .failed }
            return step.rawValue < failed.rawValue ? .done : .pending
        }
        if step == .ssh, hostPinned { return .done }
        guard running else { return .pending }
        // One step at a time: SSH until the host key is in, then Herdr (the probe does the rest in one go).
        let current: CheckStep = hostPinned ? .herdr : .ssh
        if step == current { return .checking }
        return step.rawValue < current.rawValue ? .done : .pending
    }
}
