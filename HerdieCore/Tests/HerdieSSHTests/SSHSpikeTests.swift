import CryptoKit
import Foundation
import Testing
@testable import HerdieSSH
@testable import HerdieCore

/// HERDIE_SSH_SPIKE=1 runs against HERDIE_SSH_HOST:22 (default 127.0.0.1; Remote Login on).
/// The installed line is Tailscale-only (from=…), so use the Mac's Tailscale address.
/// First run writes a key to HERDIE_SSH_KEY_FILE and fails with the line to add to ~/.ssh/authorized_keys.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HERDIE_SSH_SPIKE"] == "1"))
struct SSHSpikeTests {
    @Test func helloOverSSH() async throws {
        let env = ProcessInfo.processInfo.environment
        let keyFile = try #require(env["HERDIE_SSH_KEY_FILE"], "set HERDIE_SSH_KEY_FILE to a path under .worktrees/_bench/")
        let key: SSHKey
        if let data = FileManager.default.contents(atPath: keyFile) {
            key = try SSHKey(storageData: data)
        } else {
            key = SecureEnclave.isAvailable ? .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey()) : .p256(P256.Signing.PrivateKey())
            FileManager.default.createFile(atPath: keyFile, contents: key.storageData, attributes: [.posixPermissions: 0o600])
            Issue.record("Add to ~/.ssh/authorized_keys, then rerun:\n\(KeyInstaller.authorizedKeysLine(for: key.openSSHPublicKey))")
            return
        }
        let opener = try await SSHHCOpener.connect(
            target: SSHTarget(host: env["HERDIE_SSH_HOST"] ?? "127.0.0.1", username: NSUserName()),
            auth: key.authenticationMethod(username: NSUserName()),
            pinnedHostKey: nil,
            onHostKey: { print("host key:", HostKeyFingerprint.sha256(openSSH: $0)) }
        )
        let report = try await ConnectionProbe.run(opener: opener)
        print("spike 3:", report, "key kind:", key.openSSHPublicKey.split(separator: " ")[0])
        #expect(HCVersion.isSupported(report.hcVersion))
        await opener.shutdown()
    }
}
