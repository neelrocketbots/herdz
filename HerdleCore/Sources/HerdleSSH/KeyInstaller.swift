import Citadel
import Foundation
import HerdleCore

public enum KeyInstaller {
    /// Idempotent: creates ~/.ssh and authorized_keys if needed, appends the key once.
    /// Also shown to the user as the copy-and-run alternative.
    public static func command(for publicKey: String) -> String {
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
            + " && (grep -qxF '\(publicKey)' ~/.ssh/authorized_keys || echo '\(publicKey)' >> ~/.ssh/authorized_keys)"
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
