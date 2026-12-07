import Testing
import CryptoKit
import Foundation
@testable import HerdleSSH

@Test func p256PublicKeyText() {
    let key = SSHKey.p256(P256.Signing.PrivateKey())
    #expect(key.openSSHPublicKey.hasPrefix("ecdsa-sha2-nistp256 AAAA"))
    #expect(key.openSSHPublicKey.hasSuffix(" herdle"))
}

@Test func ed25519PublicKeyText() {
    #expect(SSHKey.ed25519(Curve25519.Signing.PrivateKey()).openSSHPublicKey.hasPrefix("ssh-ed25519 AAAA"))
}

@Test func storageRoundTrip() throws {
    let key = SSHKey.p256(P256.Signing.PrivateKey())
    let back = try SSHKey(storageData: key.storageData)
    #expect(back.openSSHPublicKey == key.openSSHPublicKey)
    let ed = SSHKey.ed25519(Curve25519.Signing.PrivateKey())
    #expect(try SSHKey(storageData: ed.storageData).openSSHPublicKey == ed.openSSHPublicKey)
}

@Test func authorizedKeysLineIsTailscaleOnly() {
    #expect(KeyInstaller.authorizedKeysLine(for: "ecdsa-sha2-nistp256 AAAAE2Vj herdle")
        == #"from="100.64.0.0/10,fd7a:115c:a1e0::/48" ecdsa-sha2-nistp256 AAAAE2Vj herdle"#)
}

@Test func installCommandIsIdempotentShell() {
    let cmd = KeyInstaller.command(for: "ecdsa-sha2-nistp256 AAAAE2Vj herdle")
    let line = #"from="100.64.0.0/10,fd7a:115c:a1e0::/48" ecdsa-sha2-nistp256 AAAAE2Vj herdle"#
    #expect(cmd.contains("grep -qxF '\(line)' ~/.ssh/authorized_keys"))
    #expect(cmd.contains("echo '\(line)' >> ~/.ssh/authorized_keys"))
    #expect(cmd.contains("chmod 600 ~/.ssh/authorized_keys"))
}

/// The quotes in from="…" must reach authorized_keys intact through the shell.
@Test func installCommandRunsInAShell() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdle-keyinstall-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let key = "ecdsa-sha2-nistp256 AAAAE2Vj herdle"
    for _ in 0..<2 {   // twice: must stay one line
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", KeyInstaller.command(for: key)]
        shell.environment = ["HOME": home.path]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
    }
    let written = try String(contentsOf: home.appendingPathComponent(".ssh/authorized_keys"), encoding: .utf8)
    #expect(written == KeyInstaller.authorizedKeysLine(for: key) + "\n")
}
