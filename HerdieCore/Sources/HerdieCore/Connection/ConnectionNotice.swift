/// The one-line connection banner shown above every screen's content while the link to the Mac isn't up.
public struct ConnectionNotice: Equatable, Sendable {
    public var title: String
    /// Why the last attempt failed, verbatim from `ConnectionError.message`.
    public var detail: String?
    /// Offer "Retry now" (skips the backoff, which can reach 30 s).
    public var offersRetry: Bool

    public init(title: String, detail: String?, offersRetry: Bool) {
        self.title = title; self.detail = detail; self.offersRetry = offersRetry
    }

    /// What VoiceOver reads: the title, then why ("Offline. Reconnecting… Can't reach Mac. Is Tailscale on?").
    public var spoken: String {
        guard let detail else { return title }
        let ended = title.last.map { ".…!?".contains($0) } ?? true
        return title + (ended ? " " : ". ") + detail
    }

    /// What to show for `state`; nil when there is nothing to say.
    /// The Agents list has its own "connecting…" header and failure card, so it passes `includeConnecting:
    /// false, includeFailure: false`; pushed screens (Chat) show everything.
    public static func make(for state: ConnectionState?, includeConnecting: Bool, includeFailure: Bool) -> ConnectionNotice? {
        switch state {
        case .connected, .idle:
            return nil
        case .connecting, .none:
            return includeConnecting ? ConnectionNotice(title: "Connecting…", detail: nil, offersRetry: false) : nil
        case .reconnecting(_, let lastError):
            return ConnectionNotice(title: "Offline. Reconnecting…", detail: lastError?.message, offersRetry: true)
        case .failed(let error):
            return includeFailure ? ConnectionNotice(title: "Not connected", detail: error.message, offersRetry: false) : nil
        }
    }
}

extension ConnectionState {
    /// True only when requests can go to the Mac.
    public var isOnline: Bool { self == .connected }
}
