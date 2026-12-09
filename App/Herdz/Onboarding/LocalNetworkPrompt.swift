import Network

/// iOS only lists an app under Local Network after it has asked. A short Bonjour browse for SSH
/// makes iOS show the prompt up front, so a later SSH connect to a LAN address isn't silently refused.
enum LocalNetworkPrompt {
    @MainActor private static var browser: NWBrowser?

    @MainActor static func trigger() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: "_ssh._tcp", domain: nil), using: .tcp)
        b.stateUpdateHandler = { _ in }
        b.start(queue: .main)
        browser = b
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            browser?.cancel()
            browser = nil
        }
    }
}
