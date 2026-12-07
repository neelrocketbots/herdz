import Testing
@testable import HerdieCore

@Test func noNoticeWhileConnected() {
    #expect(ConnectionNotice.make(for: .connected, includeConnecting: true, includeFailure: true) == nil)
    #expect(ConnectionNotice.make(for: .idle, includeConnecting: true, includeFailure: true) == nil)
}

@Test func reconnectingShowsTheLastErrorAndRetry() {
    let n = ConnectionNotice.make(for: .reconnecting(attempt: 3, lastError: .unreachable), includeConnecting: false, includeFailure: false)
    #expect(n == ConnectionNotice(title: "Reconnecting…", detail: "Can't reach Mac. Is Tailscale on?", offersRetry: true))
    #expect(ConnectionNotice.make(for: .reconnecting(attempt: 1, lastError: nil), includeConnecting: false, includeFailure: false)?.detail == nil)
}

@Test func connectingAndFailureOnlyWhereAsked() {
    #expect(ConnectionNotice.make(for: .connecting, includeConnecting: false, includeFailure: false) == nil)
    #expect(ConnectionNotice.make(for: nil, includeConnecting: true, includeFailure: true)?.title == "Connecting to your Mac…")
    #expect(ConnectionNotice.make(for: .failed(.authRefused), includeConnecting: true, includeFailure: false) == nil)
    let failed = ConnectionNotice.make(for: .failed(.authRefused), includeConnecting: true, includeFailure: true)
    #expect(failed == ConnectionNotice(title: "Not connected", detail: "Your Mac didn't accept this iPhone's key.", offersRetry: false))
}

@Test func onlyConnectedIsOnline() {
    #expect(ConnectionState.connected.isOnline)
    #expect(!ConnectionState.connecting.isOnline)
    #expect(!ConnectionState.reconnecting(attempt: 1, lastError: nil).isOnline)
}
