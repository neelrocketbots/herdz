import Citadel
import Foundation
import HerdieCore
import NIOCore

public enum KeyInstaller {
    /// Tailscale's address ranges (CGNAT IPv4 and the tailnet IPv6 prefix).
    public static let tailscaleSources = "100.64.0.0/10,fd7a:115c:a1e0::/48"

    /// The authorized_keys line: the key only works from Tailscale addresses.
    public static func authorizedKeysLine(for publicKey: String) -> String {
        #"from="\#(tailscaleSources)" \#(publicKey)"#
    }

    /// Idempotent POSIX script: creates ~/.ssh and authorized_keys if needed, appends the line once.
    /// The line is single-quoted, so its double quotes reach the file as-is.
    public static func script(for publicKey: String) -> String {
        let line = ShellQuote.single(authorizedKeysLine(for: publicKey))
        let file = "~/.ssh/authorized_keys"
        // If the last line has no trailing newline, add one first so the key is not glued onto it.
        let endLine = #"{ [ ! -s \#(file) ] || [ -z "$(tail -c1 \#(file))" ] || echo >> \#(file); }"#
        return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch \(file) && chmod 600 \(file)"
            + " && (grep -qxF \(line) \(file) || { \(endLine) && echo \(line) >> \(file); })"
    }

    /// What is sent over SSH, and shown to the user as the copy-and-run alternative.
    /// Runs `script` under /bin/sh, so it works whatever the login shell is (fish included).
    public static func command(for publicKey: String) -> String {
        ShellQuote.sh(script(for: publicKey))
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
            var output = ""
            do {
                for try await chunk in try await client.executeCommandStream(command(for: publicKey)) {
                    switch chunk {
                    case .stdout(let bytes), .stderr(let bytes): output += String(buffer: bytes)
                    }
                }
            } catch let failed as SSHClient.CommandFailed {
                throw KeyInstallError.commandFailed(exitCode: failed.exitCode, output: output)
            }
        } catch {
            try? await client.close()
            throw error
        }
        try? await client.close()
    }
}

public enum KeyInstallError: Error, Equatable {
    /// The install command ran but exited non-zero; `output` is its stdout and stderr.
    case commandFailed(exitCode: Int, output: String)

    public var message: String { "Couldn't add the key on your Mac." }

    /// For the Details area: exit code and whatever the command printed.
    public var details: String {
        switch self {
        case .commandFailed(let code, let output):
            let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "Exit code \(code)" : "Exit code \(code)\n\(text)"
        }
    }
}
