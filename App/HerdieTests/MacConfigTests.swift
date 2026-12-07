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

@MainActor
@Test func repinAndRemovePersist() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let a = MacConfigStore(defaults: defaults)
    let one = MacConfig(id: UUID(), name: "one", target: SSHTarget(host: "one", username: "u"), pinnedHostKey: "ssh-ed25519 OLD")
    let two = MacConfig(id: UUID(), name: "two", target: SSHTarget(host: "two", username: "u"), pinnedHostKey: nil)
    a.add(two)
    a.add(one)
    a.repin(id: one.id, key: "ssh-ed25519 NEW")
    #expect(MacConfigStore(defaults: defaults).current?.pinnedHostKey == "ssh-ed25519 NEW")
    a.remove(id: one.id)
    let b = MacConfigStore(defaults: defaults)
    #expect(b.macs.map(\.name) == ["two"])
    #expect(b.current?.name == "two")
}

private let oldKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
private let newKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHo2VZbXz0fjCgr3hMrO5rI9kfM7Hcf9GQ4m1bUQWqQ7"

@MainActor
@Test func trustNewKeyPinsOnlyTheKeyWhoseFingerprintWasShown() async throws {
    struct NoKey: Error {}
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    let mac = MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: oldKey)
    configs.add(mac)
    let model = AppModel(configs: configs, defaults: defaults, keyProvider: { throw NoKey() })
    model.noteHostKey(macID: mac.id, seen: newKey)
    #expect(configs.current?.pinnedHostKey == oldKey)              // seeing a key never re-pins
    #expect(await !model.trustNewHostKey(fingerprint: HostKeyFingerprint.sha256(openSSH: oldKey)))
    #expect(configs.current?.pinnedHostKey == oldKey)
    #expect(await model.trustNewHostKey(fingerprint: HostKeyFingerprint.sha256(openSSH: newKey)))
    #expect(configs.current?.pinnedHostKey == newKey)
    await model.stopConnection()
}

@MainActor
@Test func forgetMacReturnsToOnboarding() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: oldKey))
    let model = AppModel(configs: configs, defaults: defaults)
    #expect(model.isOnboarded)
    let chat = model.chatModel(for: "t1")
    await model.forgetCurrentMac()
    #expect(!model.isOnboarded)
    #expect(configs.macs.isEmpty)
    #expect(model.chatModel(for: "t1") !== chat)
    #expect(!AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults).isOnboarded)
}

@MainActor
@Test func forgetMacWithAnotherSavedSwitchesToIt() async throws {
    struct NoKey: Error {}
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    let other = MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: oldKey)
    configs.add(other)
    configs.add(MacConfig(id: UUID(), name: "b", target: SSHTarget(host: "b", username: "u"), pinnedHostKey: newKey))
    let model = AppModel(configs: configs, defaults: defaults, keyProvider: { throw NoKey() })
    await model.forgetCurrentMac()
    #expect(model.isOnboarded)                          // still set up: no onboarding
    #expect(configs.macs.map(\.id) == [other.id])
    #expect(configs.currentID == other.id)
    #expect(model.connectionState != nil)               // connecting to the remaining Mac
    #expect(AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults).isOnboarded)
    await model.stopConnection()
}

private let thirdKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGl0aGlyZGtleXRoaXJka2V5dGhpcmRrZXl0aGlyZGtleQ"

@MainActor
@Test func trustingAShownKeyRefusesWhenAThirdKeyAppeared() async throws {
    struct NoKey: Error {}
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    let mac = MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: oldKey)
    configs.add(mac)
    let model = AppModel(configs: configs, defaults: defaults, keyProvider: { throw NoKey() })
    model.noteHostKey(macID: mac.id, seen: newKey)
    model.noteHostKey(macID: mac.id, seen: thirdKey)
    #expect(await !model.trustNewHostKey(fingerprint: HostKeyFingerprint.sha256(openSSH: newKey)))
    #expect(configs.current?.pinnedHostKey == oldKey)
}

private final class MemoryStorage: CacheStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    func data(named name: String) -> Data? { lock.withLock { files[name] } }
    func write(_ data: Data, named name: String) { lock.withLock { files[name] = data } }
    func remove(named name: String) { lock.withLock { _ = files.removeValue(forKey: name) } }
    var count: Int { lock.withLock { files.count } }
}

@MainActor
@Test func forgetMacClearsSavedChatsButKeepsThePhoneKey() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let storage = MemoryStorage()
    let cache = TranscriptCache(storage: storage)
    var t = Transcript()
    t.append([.assistantText(uuid: "a", text: "hi")])
    await cache.save(TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: ["a": 11],
                                        earliestLine: 11, nextLine: 12, fileLines: 11, sizer: PageSizer()))
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") != nil)
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: oldKey))
    var loads = 0
    let model = AppModel(configs: configs, defaults: defaults, transcriptCache: cache,
                         keyProvider: { loads += 1; return SSHKey.p256(P256.Signing.PrivateKey()) })
    _ = try model.ensureKey()
    await model.forgetCurrentMac()
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
    _ = try model.ensureKey()
    #expect(loads == 1)   // the phone's key is kept, not recreated
}
