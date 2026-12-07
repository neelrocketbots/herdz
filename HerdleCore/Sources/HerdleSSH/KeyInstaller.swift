import Citadel
import Foundation
import HerdleCore

public enum KeyInstaller {
    /// Tailscale's address ranges (CGNAT IPv4 and the tailnet IPv6 prefix).
    public static let tailscaleSources = "100.64.0.0/10,fd7a:115c:a1e0::/48"

    /// The authorized_keys line: the key only works from Tailscale addresses.
    public static func authorizedKeysLine(for publicKey: String) -> String {
        #"from="\#(tailscaleSources)" \#(publicKey)"#
    }

    /// Idempotent: creates ~/.ssh and authorized_keys if needed, appends the line once.
    /// Also shown to the user as the copy-and-run alternative.
    /// The line sits in single quotes, so its double quotes reach the file as-is.
    public static func command(for publicKey: String) -> String {
        let line = authorizedKeysLine(for: publicKey)
        return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
            + " && (grep -qxF '\(line)' ~/.ssh/authorized_keys || echo '\(line)' >> ~/.ssh/authorized_keys)"
    }

    /// Logs in once with the Mac password (never stored) and installs the key.
    public static func install(
        publicKey: String,
        target: SSHTarget,
        password: String,
        pinnedHostKey: String?,
        onHostKey: @escaping @Sendable (String) -> Void
    ) async throws {
        let client = try await SSHClient.connect(
            host: target.host,
            port: target.port,
            authenticationMethod: .passwordBased(username: target.username, password: password),
            hostKeyValidator: .custom(PinningValidator(pinned: pinnedHostKey, onSeen: onHostKey)),
            reconnect: .never,
            connectTimeout: .seconds(10)
        )
        do {
            _ = try await client.executeCommand(command(for: publicKey))
        } catch {
            try? await client.close()
            throw error
        }
        try? await client.close()
    }
}
