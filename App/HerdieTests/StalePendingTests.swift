import Testing
import Foundation
import Synchronization
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func unmatchedSendGoesStaleAfterTheTimeout() async throws {
    let model = try composerModel(mac: FakeMac([claudeScreen("")]))
    model.draft = "hello world"
    await model.send()
    #expect(model.pendingItems.first?.stale == false)
    model.markStalePending(now: .now + .seconds(10))
    #expect(model.pendingItems.first?.stale == false)
    model.markStalePending(now: .now + .seconds(31))
    #expect(model.pendingItems.first?.stale == true)
}

@MainActor @Test func retryOfADeliveredSendDoesNotResend() async throws {
    let sent = Mutex<[String]>([])
    let (model, src, path, _) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]),
                                                                send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "hello world"
    await model.send()
    // hc rewrapped it: the record doesn't match exactly, so the bubble never resolved.
    src.set(path, #"{"type":"user","uuid":"u1","message":{"content":"hello\n  world"}}"# + "\n")
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    await model.retryPending(id)
    #expect(sent.withLock { $0 } == ["hello world"])
    #expect(model.pendingItems.isEmpty)
    #expect(model.queueNote == "Sent")
}

@MainActor @Test func aShellSendResolvesFromItsBashInputRecord() async throws {
    let sent = Mutex<[String]>([])
    let (model, src, path, _) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]),
                                                                send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "!pwd"
    await model.send()
    src.set(path, #"{"type":"user","uuid":"u1","message":{"content":"<bash-input>pwd</bash-input>"}}"# + "\n")
    await model.refresh()
    #expect(model.pendingItems.isEmpty)
    #expect(sent.withLock { $0 } == ["!pwd"])
}

@MainActor @Test func retryNeverRerunsADeliveredShellCommand() async throws {
    let sent = Mutex<[String]>([])
    let (model, src, path, _) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]),
                                                                send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "!git  status"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    src.set(path, #"{"type":"user","uuid":"u1","message":{"content":"<bash-input>git status\n</bash-input>"}}"# + "\n")
    await model.retryPending(id)
    #expect(sent.withLock { $0 } == ["!git  status"])
    #expect(model.pendingItems.isEmpty)
}

@MainActor @Test func retryResendsWhenNothingArrived() async throws {
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: FakeMac([claudeScreen("")]), send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    await model.retryPending(id)
    #expect(sent.withLock { $0 } == ["hello world", "hello world"])
    #expect(model.pendingItems.count == 1)
    #expect(model.pendingItems.first?.stale == false)       // a fresh bubble for the new send
}

@MainActor @Test func removeDropsAStaleBubble() async throws {
    let model = try composerModel(mac: FakeMac([claudeScreen("")]))
    model.draft = "x"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    model.removePending(try #require(model.pendingItems.first?.id))
    #expect(model.pendingItems.isEmpty)
}

/// Lets a Mac closure reach the model that is built from it (tests only).
private final class ModelBox: @unchecked Sendable { var model: ChatModel?; var src: MemorySource? }

@MainActor @Test func doubleTapRetrySendsOnce() async throws {
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: FakeMac([claudeScreen("")]), send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    async let a: Void = model.retryPending(id)
    async let b: Void = model.retryPending(id)
    _ = await (a, b)
    #expect(sent.withLock { $0 } == ["hello world", "hello world"])
    #expect(model.pendingItems.count == 1)
}

@MainActor @Test func recordLandingDuringTheGateIsNotResent() async throws {
    let sent = Mutex<[String]>([])
    let box = ModelBox()
    let landed = Mutex(false)
    let made = try composerModelWithTranscript(
        composer: FakeMac().deps(), screen: { _ in
            // The gate's dialog check: the record lands while it runs.
            if !landed.withLock({ let was = $0; $0 = true; return was }), let m = box.model {
                box.src?.set("/c/projects/-r/s1.jsonl", #"{"type":"user","uuid":"u1","message":{"content":"hello world"}}"# + "\n")
                await m.refresh()
            }
            return claudeScreen("")
        }, send: { _, text in sent.withLock { $0.append(text) } })
    let model = made.model
    box.model = model; box.src = made.src
    landed.withLock { $0 = true }                  // not during the first send
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    landed.withLock { $0 = false }
    await model.retryPending(id)
    #expect(sent.withLock { $0 } == ["hello world"])
    #expect(model.pendingItems.isEmpty)
}

@MainActor @Test func retryStopsWhenTheTranscriptCannotBeRead() async throws {
    let sent = Mutex<[String]>([])
    let (model, _, _, store) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]),
                                                               send: { _, text in sent.withLock { $0.append(text) } })
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    // The terminal has no foreground process now: nothing to read the transcript of.
    store.applySnapshot(seq: 9, terminals: [try JSONValue(parsing: composerT1JSON.replacingOccurrences(of: #","foreground":{"pid":42,"argv":["claude"]}"#, with: ""))])
    let id = try #require(model.pendingItems.first?.id)
    await model.retryPending(id)
    #expect(sent.withLock { $0 } == ["hello world"])
    #expect(model.error != nil)
    #expect(model.pendingItems.count == 1)
    #expect(model.pendingItems.first?.stale == true)
}

@MainActor @Test func staleIsHeldOffWhileWorkingOrBlocked() async throws {
    let (model, _, _, store) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]))
    model.draft = "x"
    await model.send()
    setStatus(store, "working", seq: 5)
    model.syncAgent()
    model.markStalePending(now: .now + .seconds(60))
    #expect(model.pendingItems.first?.stale == false)
    setStatus(store, "blocked", seq: 6)
    model.syncAgent()
    model.markStalePending(now: .now + .seconds(60))
    #expect(model.pendingItems.first?.stale == false)
}

@MainActor @Test func idleGraceStartsWhenTheTurnEnds() async throws {
    let (model, _, _, store) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]))
    model.draft = "x"
    await model.send()
    let t0 = ContinuousClock.now
    setStatus(store, "working", seq: 5)
    model.syncAgent(now: t0)
    setStatus(store, "idle", seq: 6)
    model.syncAgent(now: t0 + .seconds(25))
    model.markStalePending(now: t0 + .seconds(31))
    #expect(model.pendingItems.first?.stale == false)
    model.markStalePending(now: t0 + .seconds(36))
    #expect(model.pendingItems.first?.stale == true)
}

@MainActor @Test func offlineHoldsStaleOffAndReconnectGivesGrace() async throws {
    let model = try composerModel(mac: FakeMac([claudeScreen("")]))
    model.draft = "x"
    await model.send()
    let t0 = ContinuousClock.now
    model.setOnline(false, now: t0)
    model.markStalePending(now: t0 + .seconds(60))
    #expect(model.pendingItems.first?.stale == false)
    model.setOnline(true, now: t0 + .seconds(60))
    model.markStalePending(now: t0 + .seconds(65))
    #expect(model.pendingItems.first?.stale == false)
    model.markStalePending(now: t0 + .seconds(71))
    #expect(model.pendingItems.first?.stale == true)
}

/// A retry is busy from its first read to its send: keys, sends and other retries wait, or the key's recalled
/// line (Up) would merge into the retried message.
@MainActor @Test func aRetryHoldsKeysSendsAndOtherRetries() async throws {
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let (model, src, _, store) = try composerModelWithTranscript(mac: mac, send: { _, text in sent.withLock { $0.append(text) } })
    // Idle since 5, here and on the Mac: a key may go (as the last press shows).
    store.applySnapshot(seq: 500, terminals: [try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status_ms":5,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#)])
    mac.live.withLock { $0 = LiveStatus(state: "idle", statusMs: 5) }
    model.syncAgent()
    model.draft = "one"
    await model.send()
    model.draft = "two"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let ids = model.pendingItems.map(\.id)
    try #require(ids.count == 2)
    src.delay.withLock { $0 = .milliseconds(300) }
    let retry = Task { await model.retryPending(ids[0]) }
    for _ in 0..<200 where model.retrying.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(!model.retrying.isEmpty)
    #expect(!model.canPressKey)
    #expect(!model.canActOnStale(ids[1]))
    await model.pressKey(KeyCombo(.up))
    model.draft = "three"
    await model.send()
    await model.retryPending(ids[1])
    await retry.value
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(sent.withLock { $0 } == ["one", "two", "one"])
    #expect(model.draft == "three")
    await model.pressKey(KeyCombo(.up))
    #expect(mac.keys.withLock { $0 }.count == 1)
}

/// A retry whose send fails keeps its bubble (stale, with Retry), whatever the draft holds by then.
@MainActor @Test func aFailedRetryKeepsItsBubble() async throws {
    let calls = Mutex(0)
    let model = try composerModel(mac: FakeMac([claudeScreen("")]), send: { _, _ in
        if calls.withLock({ $0 += 1; return $0 }) > 1 { throw ActionError.offline }
    })
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    model.draft = "typed since"
    await model.retryPending(id)
    #expect(calls.withLock { $0 } == 2)
    #expect(model.draft == "typed since")
    #expect(model.pendingItems.map(\.text) == ["hello world"])
    #expect(model.pendingItems.first?.stale == true)
}

/// The same with an empty draft: the bubble stays rather than the text moving into the composer.
@MainActor @Test func aFailedRetryWithAnEmptyDraftKeepsItsBubble() async throws {
    let calls = Mutex(0)
    let model = try composerModel(mac: FakeMac([claudeScreen("")]), send: { _, _ in
        if calls.withLock({ $0 += 1; return $0 }) > 1 { throw ActionError.offline }
    })
    model.draft = "hello world"
    await model.send()
    model.markStalePending(now: .now + .seconds(31))
    let id = try #require(model.pendingItems.first?.id)
    await model.retryPending(id)
    #expect(model.draft == "")
    #expect(model.pendingItems.map(\.text) == ["hello world"])
    #expect(model.pendingItems.first?.stale == true)
}

@MainActor @Test func aNewSessionsFirstSendResolvesFromAnEarlierPage() async throws {
    // Sent before the session file existed. By the time it is found, Claude Code has written 40 more lines after
    // the user record (attachments, the reply), so the first read (the last 30 lines) misses it and the backfill
    // page brings it in. That page must still resolve the send, not mark the record as older than it.
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let found = Mutex(false)
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: composerT1JSON)])
    let mac = FakeMac([claudeScreen("")])
    var deps = ChatDeps(
        locate: { _ in found.withLock { $0 } ? SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) : nil },
        source: src, send: { _, _ in nil }, stop: { _ in "stopped" }, approve: { _, _, _, _ in })
    deps.screen = mac.screen
    deps.composer = mac.deps()
    let model = ChatModel(terminalID: "t1", store: store, deps: deps)
    await model.refresh()
    #expect(model.phase == .noSession)
    model.draft = "first words"
    await model.send()
    var lines = [#"{"type":"user","uuid":"u1","message":{"content":"first words"}}"#]
    for i in 0..<40 { lines.append(#"{"type":"attachment","uuid":"x\#(i)","attachment":{"type":"date"}}"#) }
    src.set(path, lines.joined(separator: "\n") + "\n")
    found.withLock { $0 = true }
    await model.refresh()
    #expect(model.pendingItems.count == 1)            // not in the first window
    await model.loadEarlier()
    #expect(model.pendingItems.isEmpty)
}
