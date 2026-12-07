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
