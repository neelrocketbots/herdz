import Testing
import CryptoKit
import Foundation
import HerdieCore
import HerdieSSH
@testable import Herdie

@MainActor
@Test func macConfigsPersist() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let a = MacConfigStore(defaults: defaults)
    let mac = MacConfig(id: UUID(), name: "my-macbook-pro", target: SSHTarget(host: "my-macbook-pro", username: "neel"), pinnedHostKey: nil)
    a.add(mac)
    var pinned = mac
    pinned.pinnedHostKey = "ssh-ed25519 AAAA"
    a.update(pinned)
    let b = MacConfigStore(defaults: defaults)
    #expect(b.macs == [pinned])
    #expect(b.current == pinned)
}

private struct NoopOpener: HCChannelOpener {
    func openChannel() async throws -> any HCChannel { throw ConnectionError.other("unused") }
    func shutdown() async {}
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String?] = []
    func add(_ v: String?) { lock.lock(); values.append(v); lock.unlock() }
    var all: [String?] { lock.lock(); defer { lock.unlock() }; return values }
}

@MainActor
@Test func openerReadsPinnedHostKeyAtConnectTime() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    let mac = MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: nil)
    configs.add(mac)
    let seen = Seen()
    let model = AppModel(
        configs: configs,
        keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
        connect: { _, _, pinned, _ in seen.add(pinned); return NoopOpener() }
    )
    let open = model.opener(for: mac)
    _ = try await open()
    var pinned = mac
    pinned.pinnedHostKey = "ssh-ed25519 AAAA"
    configs.update(pinned)
    _ = try await open()  // same closure, as a reconnect would reuse
    #expect(seen.all == [nil, "ssh-ed25519 AAAA"])
}

@MainActor
@Test func macConfigForTargetIsReusedAndPinnedOnce() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let model = AppModel(configs: MacConfigStore(defaults: defaults))
    let target = SSHTarget(host: "m", username: "u")
    let a = model.macConfig(for: target)
    let b = model.macConfig(for: target)
    #expect(a.id == b.id)
    #expect(model.configs.macs.count == 1)
    model.pinHostKeyIfNeeded(macID: a.id, seen: "ssh-ed25519 AAAA")
    model.pinHostKeyIfNeeded(macID: a.id, seen: "ssh-ed25519 BBBB")
    #expect(model.macConfig(for: target).pinnedHostKey == "ssh-ed25519 AAAA")
}
