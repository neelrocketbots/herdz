import Testing
import CryptoKit
import Foundation
import HerdieCore
@testable import HerdieSSH

@Test func p256PublicKeyText() {
    let key = SSHKey.p256(P256.Signing.PrivateKey())
    #expect(key.openSSHPublicKey.hasPrefix("ecdsa-sha2-nistp256 AAAA"))
    #expect(key.openSSHPublicKey.hasSuffix(" herdie"))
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
    #expect(KeyInstaller.authorizedKeysLine(for: "ecdsa-sha2-nistp256 AAAAE2Vj herdie")
        == #"from="100.64.0.0/10,fd7a:115c:a1e0::/48" ecdsa-sha2-nistp256 AAAAE2Vj herdie"#)
}

@Test func installCommandIsIdempotentShell() {
    let cmd = KeyInstaller.script(for: "ecdsa-sha2-nistp256 AAAAE2Vj herdie")
    let line = #"from="100.64.0.0/10,fd7a:115c:a1e0::/48" ecdsa-sha2-nistp256 AAAAE2Vj herdie"#
    #expect(cmd.contains("grep -qxF '\(line)' ~/.ssh/authorized_keys"))
    #expect(cmd.contains("echo '\(line)' >> ~/.ssh/authorized_keys"))
    #expect(cmd.contains("chmod 600 ~/.ssh/authorized_keys"))
}

/// sshd runs the command through the user's login shell, which may not be POSIX (fish).
@Test func installCommandRunsThePOSIXScriptUnderBinSh() {
    let key = "ecdsa-sha2-nistp256 AAAAE2Vj herdie"
    #expect(KeyInstaller.command(for: key) == "/bin/sh -c " + ShellQuote.single(KeyInstaller.script(for: key)))
}

/// The quotes in from="…" must reach authorized_keys intact through whichever login shell runs it.
@Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash", "/bin/dash"])
func installCommandRunsInAShell(outer: String) throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdie-keyinstall-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let key = "ecdsa-sha2-nistp256 AAAAE2Vj herdie"
    for _ in 0..<2 {   // twice: must stay one line
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: outer)
        shell.arguments = ["-c", KeyInstaller.command(for: key)]
        shell.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
    }
    let written = try String(contentsOf: home.appendingPathComponent(".ssh/authorized_keys"), encoding: .utf8)
    #expect(written == KeyInstaller.authorizedKeysLine(for: key) + "\n")
}

/// An existing key with no trailing newline must not be merged with the new line.
@Test func installCommandKeepsExistingLastLine() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("herdie-keyinstall-\(UUID().uuidString)")
    let ssh = home.appendingPathComponent(".ssh")
    try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let existing = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl old"
    try Data(existing.utf8).write(to: ssh.appendingPathComponent("authorized_keys"))   // no trailing \n
    let key = "ecdsa-sha2-nistp256 AAAAE2Vj herdie"
    var after: [String] = []
    for _ in 0..<2 {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", KeyInstaller.command(for: key)]
        shell.environment = ["HOME": home.path]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
        after.append(try String(contentsOf: ssh.appendingPathComponent("authorized_keys"), encoding: .utf8))
    }
    #expect(after[0] == existing + "\n" + KeyInstaller.authorizedKeysLine(for: key) + "\n")
    #expect(after[1] == after[0])   // second run adds nothing
}
