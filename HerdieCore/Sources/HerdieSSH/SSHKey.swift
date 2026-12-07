import CryptoKit
import Foundation
import Citadel
import NIOCore
import NIOSSH

public enum SSHKey: Sendable {
    case secureEnclave(SecureEnclave.P256.Signing.PrivateKey)
    case p256(P256.Signing.PrivateKey)
    case ed25519(Curve25519.Signing.PrivateKey)

    var nioKey: NIOSSHPrivateKey {
        switch self {
        case .secureEnclave(let k): NIOSSHPrivateKey(secureEnclaveP256Key: k)
        case .p256(let k): NIOSSHPrivateKey(p256Key: k)
        case .ed25519(let k): NIOSSHPrivateKey(ed25519Key: k)
        }
    }

    /// `ecdsa-sha2-nistp256 AAAA… herdie` — the line for authorized_keys.
    public var openSSHPublicKey: String { String(openSSHPublicKey: nioKey.publicKey) + " herdie" }

    public func authenticationMethod(username: String) -> SSHAuthenticationMethod {
        .custom(KeyAuthDelegate(username: username, key: nioKey))
    }

    /// One tag byte then the key's own representation (SE: opaque wrapped blob, usable only on this device).
    public var storageData: Data {
        switch self {
        case .secureEnclave(let k): Data([1]) + k.dataRepresentation
        case .p256(let k): Data([2]) + k.rawRepresentation
        case .ed25519(let k): Data([3]) + k.rawRepresentation
        }
    }

    public init(storageData: Data) throws {
        guard let tag = storageData.first else { throw CitadelError.invalidKeySize }
        let body = storageData.dropFirst()
        switch tag {
        case 1: self = .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: body))
        case 2: self = .p256(try P256.Signing.PrivateKey(rawRepresentation: body))
        case 3: self = .ed25519(try Curve25519.Signing.PrivateKey(rawRepresentation: body))
        default: throw CitadelError.unsupported
        }
    }
}

final class KeyAuthDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let key: NIOSSHPrivateKey
    private var offered = false

    init(username: String, key: NIOSSHPrivateKey) {
        self.username = username
        self.key = key
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        guard !offered, availableMethods.contains(.publicKey) else {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        offered = true
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(
            username: username, serviceName: "", offer: .privateKey(.init(privateKey: key))
        ))
    }
}
