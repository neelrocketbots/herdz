import Testing
import CryptoKit
import Foundation
import HerdieSSH
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func pathChangeWhileReconnectingStartsAFreshConnection() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("down") })
    app.startConnection()
    let first = try #require(app.connection)
    for _ in 0..<300 {
        if case .reconnecting = first.state { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    await app.pathSettled(NetworkPath(satisfied: true, interfaces: ["wifi"]), now: .now)       // the first path: recorded
    #expect(app.connection === first)
    await app.pathSettled(NetworkPath(satisfied: true, interfaces: ["cellular"]), now: .now)
    #expect(app.connection !== first)
    await app.stopConnection()
}

@MainActor @Test func pathChangesBeforeOnboardingDoNothing() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("down") })
    app.startConnection()
    let first = try #require(app.connection)
    for _ in 0..<300 {
        if case .reconnecting = first.state { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    await app.pathSettled(NetworkPath(satisfied: true, interfaces: ["wifi"]), now: .now)
    await app.pathSettled(NetworkPath(satisfied: true, interfaces: ["cellular"]), now: .now)
    #expect(app.connection === first)
    await app.stopConnection()
}
