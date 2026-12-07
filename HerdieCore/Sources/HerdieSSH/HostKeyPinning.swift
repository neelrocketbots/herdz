import CryptoKit
import Foundation
import HerdieCore
import NIOCore
import NIOSSH

public enum HostKeyFingerprint {
    /// OpenSSH style: `SHA256:` + unpadded base64 of SHA-256 over the key blob.
    public static func sha256(openSSH: String) -> String {
        let parts = openSSH.split(separator: " ")
        let blob = parts.count >= 2 ? Data(base64Encoded: String(parts[1])) ?? Data() : Data()
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }
}

public enum HostKeyDecision {
    /// Compares key type + blob only (comments ignored).
    public static func evaluate(pinned: String?, seen: String) -> Result<Void, ConnectionError> {
        guard let pinned else { return .success(()) }
        if normalized(pinned) == normalized(seen) { return .success(()) }
        return .failure(.hostKeyChanged(
            expected: HostKeyFingerprint.sha256(openSSH: pinned),
            received: HostKeyFingerprint.sha256(openSSH: seen)
        ))
    }

    static func normalized(_ key: String) -> String { key.split(separator: " ").prefix(2).joined(separator: " ") }
}

final class PinningValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let pinned: String?
    let onSeen: @Sendable (String) -> Void

    init(pinned: String?, onSeen: @escaping @Sendable (String) -> Void) {
        self.pinned = pinned
        self.onSeen = onSeen
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let seen = String(openSSHPublicKey: hostKey)
        onSeen(seen)
        switch HostKeyDecision.evaluate(pinned: pinned, seen: seen) {
        case .success: validationCompletePromise.succeed(())
        case .failure(let error): validationCompletePromise.fail(error)
        }
    }
}

extension HostKeyFingerprint {
    /// What to run on the Mac to see this key's fingerprint, for comparing with the one Herdie shows.
    public static func verifyCommand(openSSH: String) -> String {
        let type = openSSH.split(separator: " ").first.map(String.init) ?? ""
        let name = switch type {
        case "ssh-ed25519": "ed25519"
        case let t where t.hasPrefix("ecdsa-"): "ecdsa"
        case let t where t == "ssh-rsa" || t.hasPrefix("rsa-"): "rsa"
        default: "*"
        }
        return "ssh-keygen -lf /etc/ssh/ssh_host_\(name)_key.pub"
    }
}

public enum HostKeyRepin {
    /// The key to pin after the user confirms a changed host key: the key last seen from this Mac, and only
    /// if its fingerprint is the one shown. Otherwise nil, so a third key can't be pinned by another's confirmation.
    public static func key(seen: String?, confirmedFingerprint: String) -> String? {
        guard let seen, HostKeyFingerprint.sha256(openSSH: seen) == confirmedFingerprint else { return nil }
        return seen
    }
}
