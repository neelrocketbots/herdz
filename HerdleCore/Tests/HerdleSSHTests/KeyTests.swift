import Testing
import CryptoKit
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

@Test func installCommandIsIdempotentShell() {
    let cmd = KeyInstaller.command(for: "ecdsa-sha2-nistp256 AAAAE2Vj herdle")
    #expect(cmd.contains("grep -qxF 'ecdsa-sha2-nistp256 AAAAE2Vj herdle' ~/.ssh/authorized_keys"))
    #expect(cmd.contains("chmod 600 ~/.ssh/authorized_keys"))
}
