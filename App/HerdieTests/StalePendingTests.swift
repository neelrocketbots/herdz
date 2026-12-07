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
