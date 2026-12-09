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

@MainActor private func twoMacs() throws -> (UserDefaults, MacConfigStore, MacConfig, MacConfig) {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    let a = MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA")
    let b = MacConfig(id: UUID(), name: "b", target: SSHTarget(host: "b", username: "u"), pinnedHostKey: "ssh-ed25519 BBBB")
    configs.add(a)
    configs.add(b, makeCurrent: false)
    return (defaults, configs, a, b)
}

@MainActor @Test func addCanLeaveTheCurrentMacAlone() throws {
    let (_, configs, a, b) = try twoMacs()
    #expect(configs.currentID == a.id)
    #expect(configs.macs.map(\.id) == [a.id, b.id])
}

@MainActor @Test func draftMacDoesNotChangeCurrent() throws {
    let (defaults, configs, a, _) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    let r = app.draftMac(for: SSHTarget(host: "c", username: "u"))
    #expect(r.created)
    #expect(configs.currentID == a.id)
    #expect(app.isOnboarded)                             // the app doesn't flip to onboarding
    let again = app.draftMac(for: SSHTarget(host: "c", username: "u"))
    #expect(!again.created && again.mac.id == r.mac.id)
    #expect(!app.draftMac(for: a.target).created)
}

@MainActor @Test func discardDraftMacRemovesOnlyTheDraft() throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    let c = app.draftMac(for: SSHTarget(host: "c", username: "u")).mac
    app.discardDraftMac(c.id)
    #expect(configs.macs.map(\.id) == [a.id, b.id])
    app.discardDraftMac(a.id)                            // never the current one
    #expect(configs.macs.map(\.id) == [a.id, b.id])
}

@MainActor @Test func switchMacClearsTheStoreAndChats() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let cache = TranscriptCache(storage: MemoryStorage())
    var t = Transcript()
    t.append([.assistantText(uuid: "a", text: "hi")])
    await cache.save(TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: ["a": 11],
                                        earliestLine: 11, nextLine: 12, fileLines: 11, sizer: PageSizer()))
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") != nil)
    let app = AppModel(configs: configs, defaults: defaults, transcriptCache: cache,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    app.store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"foreground":{"pid":1,"argv":["claude"]}}"#)])
    app.store.setLayout(try HerdrLayout(doc: JSONValue(parsing: #"{"spaces":[{"id":"s","name":"web","panes":[]}]}"#)))
    #expect(!app.store.layout.spaces.isEmpty)
    app.banners.previewShow(.blocked("t1"), name: "web", detail: "x")
    let before = app.chatModel(for: "t1")
    await app.switchMac(to: b.id)
    #expect(configs.currentID == b.id)
    #expect(app.store.terminals.isEmpty)
    #expect(app.store.layout == .empty)
    #expect(app.banners.current == nil)
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
    #expect(app.chatModel(for: "t1") !== before)
    #expect(app.connection != nil)
    await app.switchMac(to: a.id)
    #expect(configs.currentID == a.id)
    await app.stopConnection()
}

@MainActor @Test func switchRefusesAnUnpinnedMac() async throws {
    let (defaults, configs, a, _) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    let c = app.draftMac(for: SSHTarget(host: "c", username: "u")).mac
    await app.switchMac(to: c.id)
    #expect(configs.currentID == a.id)
}

@MainActor @Test func forgetAnotherMacKeepsTheCurrentOne() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    await app.forgetMac(b.id)
    #expect(configs.macs.map(\.id) == [a.id])
    #expect(configs.currentID == a.id)
    #expect(app.isOnboarded)
}

@Test func macDraftPort() {
    #expect(MacDraft(host: "m", username: "u").target.port == 22)
    #expect(MacDraft(host: "m", username: "u", port: "2222").target.port == 2222)
    #expect(MacDraft(host: "m", username: "u", port: " 2222 ").isValid)
    #expect(!MacDraft(host: "m", username: "u", port: "0").isValid)
    #expect(!MacDraft(host: "m", username: "u", port: "70000").isValid)
    #expect(!MacDraft(host: "m", username: "u", port: "ssh").isValid)
}

@Test func machineStatusDots() {
    let a = UUID(), b = UUID()
    #expect(MachineStatus.of(macID: a, currentID: a, state: .connected) == .connected)
    #expect(MachineStatus.of(macID: a, currentID: a, state: .connecting) == .connecting)
    #expect(MachineStatus.of(macID: a, currentID: a, state: .reconnecting(attempt: 2, lastError: nil)) == .connecting)
    #expect(MachineStatus.of(macID: a, currentID: a, state: .failed(.authRefused)) == .failed)
    #expect(MachineStatus.of(macID: a, currentID: a, state: nil) == .offline)
    #expect(MachineStatus.of(macID: a, currentID: a, state: .idle) == .offline)
    #expect(MachineStatus.of(macID: b, currentID: a, state: .connected) == .other)
}

@MainActor @Test func forgetCurrentWithTwoPinnedSwitchesAndClears() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    app.store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"foreground":{"pid":1,"argv":["claude"]}}"#)])
    await app.forgetMac(a.id)
    #expect(configs.macs.map(\.id) == [b.id])
    #expect(configs.currentID == b.id)
    #expect(app.store.terminals.isEmpty)
    #expect(app.isOnboarded)
    await app.stopConnection()
}

@MainActor @Test func discardDraftsKeepsAPassedMac() throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    let c = app.draftMac(for: SSHTarget(host: "c", username: "u")).mac
    let d = app.draftMac(for: SSHTarget(host: "d", username: "u")).mac
    app.discardDrafts([c.id, d.id], keeping: d.id)
    #expect(configs.macs.map(\.id) == [a.id, b.id, d.id])
    #expect(configs.currentID == a.id)
}

@MainActor @Test func halfAddedMacsArePrunedAtLaunch() throws {
    let (defaults, configs, a, b) = try twoMacs()
    configs.add(MacConfig(id: UUID(), name: "c", target: SSHTarget(host: "c", username: "u"), pinnedHostKey: "ssh-ed25519 CCCC", verified: false),
                makeCurrent: false)
    _ = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    #expect(MacConfigStore(defaults: defaults).macs.map(\.id) == [a.id, b.id])
}

// MARK: a Mac is kept only once Checking passes

/// Onboarding: the attempt's host key gets pinned in the handshake, then the Mac refuses the key. Relaunching
/// starts setup over with nothing saved, not with a pinned Mac that never worked.
@MainActor @Test func aFailedOnboardingAttemptIsGoneAtLaunch() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    let m = app.macConfig(for: SSHTarget(host: "m", username: "wrong"))
    app.pinHostKeyIfNeeded(macID: m.id, seen: "ssh-ed25519 AAAA")
    #expect(app.configs.current?.verified == false)
    let relaunched = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    #expect(relaunched.configs.macs.isEmpty)
    #expect(!relaunched.isOnboarded)
}

/// Back, fix the user, Continue: the first attempt doesn't stay as a second Mac with the same name.
@MainActor @Test func anotherAddressInOnboardingReplacesTheFailedOne() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    let wrong = app.macConfig(for: SSHTarget(host: "m", username: "wrong"))
    app.pinHostKeyIfNeeded(macID: wrong.id, seen: "ssh-ed25519 AAAA")
    let right = app.macConfig(for: SSHTarget(host: "m", username: "u"))
    #expect(app.configs.macs.map(\.id) == [right.id])
    #expect(app.configs.currentID == right.id)
    #expect(app.macConfig(for: right.target).id == right.id)    // Try again reuses it
}

@MainActor @Test func onlyAPassedCheckFinishesOnboarding() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    let m = app.macConfig(for: SSHTarget(host: "m", username: "u"))
    app.pinHostKeyIfNeeded(macID: m.id, seen: "ssh-ed25519 AAAA")
    app.finishOnboarding()
    #expect(!app.isOnboarded)                            // pinned isn't enough
    app.markVerified(m.id)
    #expect(app.isOnboarded)
    let relaunched = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    #expect(relaunched.configs.macs.map(\.id) == [m.id])
    #expect(relaunched.isOnboarded)
    await app.stopConnection()
}

/// Add Mac: trying a second address drops the first attempt; an unverified Mac can't be switched to, even pinned.
@MainActor @Test func addMacKeepsOneAttemptAndNeverSwitchesToAnUnverifiedOne() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    let c = app.draftMac(for: SSHTarget(host: "c", port: 2299, username: "u")).mac
    app.pinHostKeyIfNeeded(macID: c.id, seen: "ssh-ed25519 CCCC")
    let d = app.draftMac(for: SSHTarget(host: "c", username: "u")).mac
    #expect(configs.macs.map(\.id) == [a.id, b.id, d.id])
    app.pinHostKeyIfNeeded(macID: d.id, seen: "ssh-ed25519 CCCC")
    await app.switchMac(to: d.id)
    #expect(configs.currentID == a.id)
    app.markVerified(d.id)
    await app.switchMac(to: d.id)
    #expect(configs.currentID == d.id)
    await app.stopConnection()
}

@MainActor @Test func macsSavedBeforeTheFlagAreVerifiedWhenPinned() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a","target":{"host":"a","port":22,"username":"u"},"pinnedHostKey":"ssh-ed25519 AAAA"},"#
        + #"{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","name":"b","target":{"host":"b","port":22,"username":"u"}}]"#
    defaults.set(Data(json.utf8), forKey: MacConfigStore.defaultsKey)
    let configs = MacConfigStore(defaults: defaults)
    #expect(configs.macs.map(\.verified) == [true, false])
    _ = AppModel(configs: configs, defaults: defaults)
    #expect(configs.macs.map(\.name) == ["a"])
}

// MARK: Edit

@MainActor @Test func editingAnotherMacChangesItOnlyOnceChecked() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults)
    let draft = app.draftMac(for: SSHTarget(host: "b2", username: "u"), pinning: nil).mac
    await app.applyEdit(of: b.id, from: draft.id)        // not checked yet: nothing changes
    #expect(configs.macs.first { $0.id == b.id }?.target.host == "b")
    app.pinHostKeyIfNeeded(macID: draft.id, seen: "ssh-ed25519 NEW")
    app.markVerified(draft.id)
    await app.applyEdit(of: b.id, from: draft.id)
    let edited = try #require(configs.macs.first { $0.id == b.id })
    #expect(edited.target == SSHTarget(host: "b2", username: "u"))
    #expect(edited.name == "b2")                         // named after its address, so it follows
    #expect(edited.pinnedHostKey == "ssh-ed25519 NEW")
    #expect(configs.macs.map(\.id) == [a.id, b.id])     // the draft went
    #expect(configs.currentID == a.id)
    #expect(app.otherMac(at: a.target, than: b.id)?.id == a.id)
    #expect(app.otherMac(at: edited.target, than: b.id) == nil)
}

@MainActor @Test func editingTheCurrentMacStartsOverOnTheNewAddress() async throws {
    let (defaults, configs, a, _) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    let g0 = app.macGeneration
    let draft = app.draftMac(for: SSHTarget(host: "a", port: 2222, username: "u"), pinning: a.pinnedHostKey).mac
    #expect(draft.pinnedHostKey == a.pinnedHostKey)       // same host: same key expected
    app.markVerified(draft.id)
    await app.applyEdit(of: a.id, from: draft.id)
    #expect(configs.current?.target.port == 2222)
    #expect(configs.current?.id == a.id)
    #expect(app.macGeneration == g0 + 1)
    #expect(app.connection != nil)
    #expect(app.isOnboarded)
    await app.stopConnection()
}

@MainActor @Test func forgetCurrentPromotesAPinnedMacNotAnUnpinnedOne() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    let a = MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: oldKey)
    let b = MacConfig(id: UUID(), name: "b", target: SSHTarget(host: "b", username: "u"), pinnedHostKey: newKey)
    configs.add(a)
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    let draft = app.draftMac(for: SSHTarget(host: "c", username: "u")).mac   // half-added, before b
    configs.add(b, makeCurrent: false)
    await app.forgetMac(a.id)
    #expect(configs.currentID == b.id)
    #expect(app.isOnboarded)
    #expect(configs.macs.map(\.id) == [draft.id, b.id])
    await app.stopConnection()
}

@MainActor @Test func forgetCurrentWithOnlyAnUnpinnedMacLeftReturnsToOnboarding() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    let a = MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: oldKey)
    configs.add(a)
    let app = AppModel(configs: configs, defaults: defaults)
    _ = app.draftMac(for: SSHTarget(host: "c", username: "u"))
    await app.forgetMac(a.id)
    #expect(!app.isOnboarded)
    #expect(configs.macs.isEmpty)
    #expect(app.connection == nil)
}

@MainActor private func waitConnected(_ app: AppModel) async throws {
    for _ in 0..<500 where app.connectionState != .connected || app.connection?.requests == nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(app.connectionState == .connected)
}

/// hc addresses repeat across Macs (both have a `t1`): what was built for Mac A must never reach Mac B.
@MainActor @Test func depsBuiltForOneMacNeverReachAnother() async throws {
    let (defaults, configs, a, b) = try twoMacs()
    let macA = RecordingOpener(), macB = RecordingOpener()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { target, _, _, _ in target.host == "a" ? macA : macB })
    app.startConnection()
    try await waitConnected(app)
    let chat = app.chatDeps()
    let terminal = app.liveTerminalDeps()
    _ = try? await chat.send("t1", "on a")               // still Mac A: goes there
    #expect(macA.actions == ["terminal.send"])
    await app.switchMac(to: b.id)
    #expect(configs.currentID == b.id)
    try await waitConnected(app)
    await #expect(throws: ActionError.offline) { _ = try await chat.send("t1", "hi") }
    await #expect(throws: ActionError.offline) { _ = try await chat.stop("t1") }
    await #expect(throws: ActionError.offline) { _ = try await chat.screen?("t1") }
    await #expect(throws: ActionError.offline) { _ = try await chat.locate(42) }
    await #expect(throws: (any Error).self) { try await chat.composer?.keys("t1", ["Up"]) }
    await #expect(throws: (any Error).self) { _ = try await chat.composer?.status("t1") }
    await #expect(throws: (any Error).self) { _ = try await chat.source.read(path: "/p", offset: 1, limit: 10) }
    await #expect(throws: ActionError.offline) { _ = try await chat.runner?.run("ls", timeout: 1) }
    await #expect(throws: ActionError.offline) { try await terminal.keys("t1", ["Up"]) }
    await #expect(throws: ActionError.offline) { try await terminal.send("t1", "hi") }
    await #expect(throws: ActionError.offline) { _ = try await terminal.screen("t1", 0) }
    #expect(macB.actions.isEmpty)
    // Deps built now are Mac B's.
    _ = try? await app.chatDeps().send("t1", "on b")
    #expect(macB.actions == ["terminal.send"])
    await app.stopConnection()
}

/// A prompt card's keys are bound to the Mac the deps were built for, like `approve`.
@MainActor @Test func anAnswerBuiltForOneMacNeverReachesAnother() async throws {
    let (defaults, configs, _, b) = try twoMacs()
    let macA = RecordingOpener(), macB = RecordingOpener()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { target, _, _, _ in target.host == "a" ? macA : macB })
    app.startConnection()
    try await waitConnected(app)
    let chat = app.chatDeps()
    let run = PromptRun(statusKind: "permission",
                        expected: ApprovalExpectation(toolUseID: nil, prompt: PromptStamp(statusMs: 1, msg: "approve plan")),
                        steps: PromptSteps.escape)
    _ = try? await chat.answer("t1", run) { _ in .unknown }   // still Mac A: its check goes there
    #expect(macA.actions.contains("terminal.get"))
    await app.switchMac(to: b.id)
    try await waitConnected(app)
    await #expect(throws: ActionError.offline) { try await chat.answer("t1", run) { _ in .unknown } }
    #expect(macB.actions.isEmpty)
    await app.stopConnection()
}

@MainActor @Test func aMacChangeBumpsTheGeneration() async throws {
    let (defaults, configs, _, b) = try twoMacs()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { _, _, _, _ in throw ConnectionError.other("offline") })
    let g0 = app.macGeneration
    app.banners.visibleChatID = "t7"
    await app.switchMac(to: b.id)
    #expect(app.macGeneration == g0 + 1)
    #expect(app.banners.visibleChatID == nil)
    app.banners.visibleChatID = "t7"
    await app.forgetCurrentMac()
    #expect(app.macGeneration == g0 + 2)
    #expect(app.banners.visibleChatID == nil)
    await app.stopConnection()
}

/// Forget the last Mac, onboard another: the slash catalog follows the new Mac (no relaunch needed).
@MainActor @Test func theSlashCatalogFollowsAMacOnboardedAfterForgettingTheLast() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    let macA = RecordingOpener(), macC = RecordingOpener()
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { target, _, _, _ in target.host == "a" ? macA : macC })
    app.startConnection()
    try await waitConnected(app)
    _ = app.chatDeps()                                   // the catalog exists, bound to Mac A
    await app.forgetCurrentMac()
    #expect(!app.isOnboarded)
    let c = app.macConfig(for: SSHTarget(host: "c", username: "u"))
    app.pinHostKeyIfNeeded(macID: c.id, seen: "ssh-ed25519 CCCC")
    app.finishOnboarding()
    try await waitConnected(app)
    let execs = macC.log.all.filter { $0 == "machine.exec" }.count
    let catalog = try #require(app.chatDeps().composer?.catalog)
    _ = await catalog.load(configDir: "/c", cwd: "/r")
    #expect(macC.log.all.filter { $0 == "machine.exec" }.count > execs)
    await app.stopConnection()
}

@MainActor @Test func machineRowDetailSaysStateVersionAndPlace() {
    let a = MacConfig(id: UUID(), name: "my-macbook-pro", target: SSHTarget(host: "my-macbook-pro", username: "neel"), pinnedHostKey: nil)
    let b = MacConfig(id: UUID(), name: "studio", target: SSHTarget(host: "studio.local", username: "neel"), pinnedHostKey: nil)
    #expect(MachineRow.detail(mac: a, status: .connected, others: [a, b], hcVersion: "0.1.23") == "Connected · hc 0.1.23")
    #expect(MachineRow.detail(mac: a, status: .connecting, others: [a, b], hcVersion: "0.1.23") == "Connecting")
    #expect(MachineRow.detail(mac: b, status: .other, others: [a, b], hcVersion: nil) == "studio.local")
}

@MainActor @Test func machineRowDetailShowsTheUserWhenTwoMacsShareAHost() {
    let a = MacConfig(id: UUID(), name: "work", target: SSHTarget(host: "127.0.0.1", username: "neel"), pinnedHostKey: nil)
    let b = MacConfig(id: UUID(), name: "test", target: SSHTarget(host: "127.0.0.1", username: "ci"), pinnedHostKey: nil)
    #expect(MachineRow.detail(mac: b, status: .other, others: [a, b], hcVersion: nil) == "ci@127.0.0.1")
    #expect(MachineRow.detail(mac: a, status: .failed, others: [a, b], hcVersion: nil) == "Can't connect · neel@127.0.0.1")
}
