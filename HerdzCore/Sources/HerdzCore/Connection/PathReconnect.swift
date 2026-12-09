/// The phone's network, as `NWPathMonitor` reports it: whether it can reach anything, and over which kinds of link
/// ("wifi", "cellular", "wired", "other").
public struct NetworkPath: Equatable, Sendable {
    public var satisfied: Bool
    public var interfaces: Set<String>
    public init(satisfied: Bool, interfaces: Set<String>) { self.satisfied = satisfied; self.interfaces = interfaces }
}

public enum PathReconnect {
    /// A change counts once it has held this long (paths flap while Wi-Fi hands over).
    public static let settle: Duration = .seconds(1)
    /// At most one path-driven restart this often.
    public static let minimumGap: Duration = .seconds(5)

    /// Whether a settled path change should replace the connection now, instead of waiting out the backoff or
    /// the 40 s heartbeat. Reconnecting: any change. Connected: only when the path was down or an interface went
    /// away (the socket may be on it); a gained one leaves a working link alone. Failed needs the user; idle and
    /// connecting have nothing to hurry.
    public static func shouldReconnect(from old: NetworkPath?, to new: NetworkPath, state: ConnectionState?, sinceLast: Duration?) -> Bool {
        guard let old, new.satisfied, old != new else { return false }
        if let sinceLast, sinceLast < minimumGap { return false }
        switch state {
        case .reconnecting?: return true
        case .connected?: return !old.satisfied || !old.interfaces.isSubset(of: new.interfaces)
        case .idle?, .connecting?, .failed?, nil: return false
        }
    }
}
