import Testing
import Foundation
import HerdieCore
import HerdieSSH
@testable import Herdie

struct ForegroundReturnTests {
    let start = ContinuousClock.now

    @Test func notBackgroundedKeepsConnection() {
        #expect(!AppModel.shouldRestart(backgroundedAt: nil, now: start, state: .connected))
        #expect(!AppModel.shouldRestart(backgroundedAt: nil, now: start, state: .reconnecting(attempt: 3, lastError: nil)))
    }

    @Test func quickSwitchKeepsLiveConnection() {
        #expect(!AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(2), state: .connected))
    }

    @Test func longAbsenceRestarts() {
        #expect(AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(5), state: .connected))
        #expect(AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(600), state: .connected))
    }

    @Test func quickSwitchRestartsAConnectionThatIsNotConnected() {
        #expect(AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(1), state: .reconnecting(attempt: 2, lastError: .unreachable)))
        #expect(AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(1), state: .failed(.authRefused)))
        #expect(AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(1), state: .connecting))
    }

    /// No connection left (the background stop ran): a plain start handles it.
    @Test func noConnectionDoesNotRestart() {
        #expect(!AppModel.shouldRestart(backgroundedAt: start, now: start + .seconds(60), state: nil))
    }
}

@MainActor
@Test func missingKeyIsFatalWithFriendlyCopy() async throws {
    struct KeychainDown: Error {}
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    let mac = MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: nil)
    configs.add(mac)
    let model = AppModel(configs: configs, keyProvider: { throw KeychainDown() })
    do {
        _ = try await model.opener(for: mac)()
        Issue.record("opened without a key")
    } catch {
        let mapped = SSHErrorMapping.map(error)
        #expect(mapped == .keyUnavailable)
        #expect(mapped.isFatal)
        #expect(mapped.message == "Couldn't create a key on this iPhone.")
    }
}

@MainActor
@Test func chatModelSurvivesReconnect() async throws {
    struct NoKey: Error {}
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "k"))
    let model = AppModel(configs: configs, keyProvider: { throw NoKey() })
    model.startConnection()
    let chat = model.chatModel(for: "t1")
    await model.restartConnection()
    #expect(model.chatModel(for: "t1") === chat)
    await model.stopConnection()
    #expect(model.chatModel(for: "t1") === chat)
}

@MainActor
@Test func chatModelsResetWhenTheMacChanges() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "k"))
    let model = AppModel(configs: configs)
    let chat = model.chatModel(for: "t1")
    _ = model.macConfig(for: SSHTarget(host: "b", username: "u"))
    #expect(model.chatModel(for: "t1") !== chat)
}

@MainActor @Test func reopenedChatStartsFromTheCurrentAgent() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults))
    app.store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let chat = app.chatModel(for: "t1")
    #expect(!chat.isBlocked)
    // Blocked while the chat was closed: reopening sees it at once, so the view doesn't take it as a new block.
    app.store.apply(HerdrEvent(type: "status", terminal: "t1", seq: 2, data: ["status": .object(["state": .string("blocked")])]))
    #expect(app.chatModel(for: "t1") === chat)
    #expect(chat.isBlocked)
}

@MainActor
@Test func onlyTheRecentChatsAreKept() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "k"))
    let model = AppModel(configs: configs, defaults: defaults)
    let first = model.chatModel(for: "t0")
    let second = model.chatModel(for: "t1")
    for i in 2..<AppModel.keptChats { _ = model.chatModel(for: "t\(i)") }
    #expect(model.chatModel(for: "t0") === first)                     // used again: now the most recent
    _ = model.chatModel(for: "t9")                                    // pushes out t1, the least recent
    #expect(model.chatModel(for: "t1") !== second)
    let kept = model.chatModel(for: "t1")
    model.trimChatModels()                                            // keeps only t1, the most recent
    #expect(model.chatModel(for: "t1") === kept)
    #expect(model.chatModel(for: "t0") !== first)                     // dropped: a new instance
}

@MainActor
@Test func chatTrimsItsTranscriptWhenItLeavesTheScreen() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let lines = (1...2_100).map { #"{"type":"assistant","uuid":"a\#($0)","message":{"content":[{"type":"text","text":"m\#($0)"}]}}"# }
    src.set(path, lines.joined(separator: "\n") + "\n")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in }))
    await model.refresh()
    while model.hasEarlier { await model.loadEarlier() }
    #expect(model.transcript.items.count == 2_100)
    await model.trimOffscreen()
    #expect(model.transcript.items.count == ChatModel.offscreenItems)
    #expect(model.transcript.items.last?.id == "a2100#0")
    #expect(model.hasEarlier)
}

/// A quick pop and re-push overlaps runs: the chat is back on screen, so the leaving run must not trim it.
@MainActor
@Test func chatOnScreenIsNotTrimmed() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let lines = (1...2_100).map { #"{"type":"assistant","uuid":"a\#($0)","message":{"content":[{"type":"text","text":"m\#($0)"}]}}"# }
    src.set(path, lines.joined(separator: "\n") + "\n")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in }))
    let run = Task { await model.run() }
    while model.phase != .loaded { await Task.yield() }
    while model.hasEarlier { await model.loadEarlier() }
    #expect(model.activeRuns == 1)
    await model.trimOffscreen()
    #expect(model.transcript.items.count == 2_100)
    run.cancel()
    await run.value
    #expect(model.activeRuns == 0)
    #expect(model.transcript.items.count == ChatModel.offscreenItems)  // the run's end trims it
}

/// Read state now lives in Herdr's shared `herdr.seen` label; the old phone-only copy is dropped.
@MainActor
@Test func oldPhoneOnlySeenStoreIsDropped() throws {
    UserDefaults.standard.set(["t1": 3], forKey: "herdie.lastSeenTurn")
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    _ = AppModel(configs: MacConfigStore(defaults: defaults))
    #expect(UserDefaults.standard.object(forKey: "herdie.lastSeenTurn") == nil)
}

/// Re-pushed while the leaving run's trim waits for the reader (a read holds it): the trim is skipped.
@MainActor
@Test(.timeLimit(.minutes(1))) func repushDuringAWaitingTrimKeepsThePages() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let lines = (1...2_100).map { #"{"type":"assistant","uuid":"a\#($0)","message":{"content":[{"type":"text","text":"m\#($0)"}]}}"# }
    src.set(path, lines.joined(separator: "\n") + "\n")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    let model = ChatModel(terminalID: "t1", store: store, deps: ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src, send: { _, _ in nil }, stop: { _ in "" }, approve: { _, _, _, _ in }))
    await model.refresh()
    while model.hasEarlier { await model.loadEarlier() }
    #expect(model.transcript.items.count == 2_100)
    src.delay.withLock { $0 = .milliseconds(300) }
    let reads = src.reads.withLock { $0.count }
    let busy = Task { await model.refresh() }                   // holds the reader during a slow read
    while src.reads.withLock({ $0.count }) == reads { await Task.yield() }
    let trim = Task { await model.trimOffscreen() }             // off screen: waits for the reader
    let run = Task { await model.run() }                        // re-pushed meanwhile
    while model.activeRuns == 0 { await Task.yield() }
    await trim.value
    await busy.value
    await model.refresh()
    #expect(model.transcript.items.count == 2_100)              // still on screen: nothing cut
    run.cancel()
    await run.value
    #expect(model.transcript.items.count == ChatModel.offscreenItems)
}

/// Checking a new Mac must not show the previous Mac's key (or count SSH as done from it) before running.
@MainActor @Test func checkingANewMacShowsNoKeyOfTheLastOne() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "k"))
    let model = AppModel(configs: configs)
    #expect(model.pinnedHostKey(for: SSHTarget(host: "b", username: "u")) == nil)
    #expect(model.pinnedHostKey(for: SSHTarget(host: "a", username: "u")) == "k")
}

/// Hosted by a test run, the app never SSHes to a Mac saved in the simulator's defaults.
@Test func testHostIsDetected() {
    #expect(TestHost.isActive(environment: ["XCTestConfigurationFilePath": "/x.xctestconfiguration"], xctestLoaded: false))
    #expect(TestHost.isActive(environment: [:], xctestLoaded: true))
    #expect(!TestHost.isActive(environment: [:], xctestLoaded: false))
    #expect(TestHost.isActive())                       // this process
}

@MainActor @Test func theTestHostsModelNeverConnects() async throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    let app = AppModel.forApp(testHost: true, configs: configs, defaults: defaults)
    #expect(app.isOnboarded)
    app.scenePhaseChanged(.active)
    #expect(app.connection == nil)                     // no start, and no path watcher to start one
    app.pathSettleDelay = .milliseconds(10)
    app.pathChanged(NetworkPath(satisfied: true, interfaces: ["wifi"]))
    try await Task.sleep(for: .milliseconds(200))
    #expect(app.connection == nil)
    // Even an explicit start reaches no Mac: no key (nor Keychain), and the connect seam refuses.
    app.startConnection()
    let c = try #require(app.connection)
    for _ in 0..<300 where c.state != .failed(.keyUnavailable) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(c.state == .failed(.keyUnavailable))
    await app.stopConnection()
}

@MainActor private func appWithChats(_ n: Int) throws -> (AppModel, [ChatModel]) {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "k"))
    let model = AppModel(configs: configs, defaults: defaults)
    return (model, (0..<n).map { model.chatModel(for: "t\($0)") })
}

/// A memory warning keeps any chat whose state would be lost: a draft, an attachment, or the chat on screen.
@MainActor
@Test func memoryWarningKeepsChatsWithUnsentWork() async throws {
    let (model, chats) = try appWithChats(4)                           // t3 is the most recent
    chats[0].draft = "half a thought"
    chats[1].attach(ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data()))
    model.trimChatModels()
    #expect(model.chatModel(for: "t0") === chats[0])
    #expect(model.chatModel(for: "t1") === chats[1])
    #expect(model.chatModel(for: "t2") !== chats[2])                   // nothing to lose: dropped
}

@MainActor
@Test func memoryWarningKeepsTheChatOnScreen() async throws {
    let (model, chats) = try appWithChats(2)
    let onScreen = chats[0]
    _ = model.chatModel(for: "t1")                                     // t1 is the most recent, t0 still on screen
    let running = Task { await onScreen.run() }
    for _ in 0..<500 where !onScreen.isOnScreen { try await Task.sleep(for: .milliseconds(10)) }
    #expect(onScreen.isOnScreen)
    model.trimChatModels()
    #expect(model.chatModel(for: "t0") === onScreen)
    running.cancel()
    await running.value
}

/// Opening more chats than are kept never pushes out one holding a draft.
@MainActor
@Test func recentChatsCapKeepsDrafts() throws {
    let (model, chats) = try appWithChats(1)
    chats[0].draft = "keep me"
    for i in 1...AppModel.keptChats { _ = model.chatModel(for: "t\(i)") }
    #expect(model.chatModel(for: "t0") === chats[0])
}
