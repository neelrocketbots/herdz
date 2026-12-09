public enum ConnectionError: Error, Equatable, Sendable {
    case unreachable
    /// iOS refused the socket (EPERM): Local Network access is off for Herdie, or the address isn't on Tailscale.
    case localNetworkBlocked
    case authRefused
    case remoteLoginOff
    case hcNotFound
    case hcTooOld(String)
    case hostKeyChanged(expected: String, received: String)
    /// The app couldn't load or create its SSH key (Keychain / Secure Enclave).
    case keyUnavailable
    case other(String)

    public var message: String {
        switch self {
        case .unreachable: "Can't reach Mac. Is Tailscale on?"
        case .localNetworkBlocked: "iPhone blocked the connection. Use your Mac's Tailscale address, or allow Local Network for Herdie in Settings."
        case .authRefused: "Your Mac didn't accept this iPhone's key."
        case .remoteLoginOff: "Mac refused the connection."
        case .hcNotFound: "Herdr not found on Mac."
        case .hcTooOld(let version): "Herdr on your Mac is hc \(version); Herdie needs \(HCVersion.minimum) or newer."
        case .hostKeyChanged: "This Mac's identity changed."
        case .keyUnavailable: "Couldn't create a key on this iPhone."
        case .other(let detail): detail
        }
    }

    /// `message`, naming the port where it matters: a refused connection is as often a wrong port as Remote Login off.
    public func message(port: Int) -> String {
        if case .remoteLoginOff = self { return "Mac refused port \(port). Is Remote Login on?" }
        return message
    }

    /// Fatal errors stop retrying until the user acts.
    public var isFatal: Bool {
        switch self {
        case .authRefused, .hcNotFound, .hcTooOld, .hostKeyChanged, .keyUnavailable: true
        case .unreachable, .localNetworkBlocked, .remoteLoginOff, .other: false
        }
    }

    /// What the user can do about this error, most useful first.
    public var recoveries: [ConnectionRecovery] {
        switch self {
        case .hostKeyChanged: [.tryAgain, .trustNewKey, .forgetMac]
        case .authRefused: [.setUpKeyAgain, .tryAgain, .forgetMac]
        case .hcNotFound, .hcTooOld: [.tryAgain, .forgetMac]
        case .keyUnavailable, .unreachable, .localNetworkBlocked, .remoteLoginOff, .other: [.tryAgain]
        }
    }

    /// Transport-independent mapping. SSH adds its own on top (HerdieSSH.SSHErrorMapping).
    public static func from(_ error: Error) -> ConnectionError {
        if let e = error as? ConnectionError { return e }
        if let e = error as? HCError {
            switch e {
            case .exited(127, _): return .hcNotFound
            case .exited(let code, let stderr): return .other("hc exited \(code): \(stderr)")
            case .closed(let detail): return .other(detail)
            case .rpc(_, let message, _, _): return .other(message)
            case .malformed(let s): return .other(s)
            }
        }
        return .other(String(describing: error))
    }
}

/// A way out of a connection failure, offered on the failure card.
public enum ConnectionRecovery: Hashable, Sendable {
    case tryAgain
    /// Host key changed: after confirming the new fingerprint, pin it and reconnect.
    case trustNewKey
    /// The Mac refused this iPhone's key: show the install command again, then re-check.
    case setUpKeyAgain
    /// Remove this Mac and return to onboarding.
    case forgetMac
}
