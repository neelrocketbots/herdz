import Testing
import Synchronization
@testable import HerdzCore

@Test func idleReadsStretchTheGapToFourTicks() {
    #expect((0...5).map { PollPace.ticks(unchanged: $0, failures: 0, saving: false) } == [1, 2, 4, 4, 4, 4])
}

@Test func failuresKeepTheirOldBackoff() {
    #expect((0...5).map { PollPace.ticks(unchanged: 0, failures: $0, saving: false) } == [1, 2, 4, 5, 5, 5])
    #expect(PollPace.delay(base: .seconds(2), failures: 3) == .seconds(10))
}

@Test func savingDoublesEveryPace() {
    #expect(PollPace.ticks(unchanged: 0, failures: 0, saving: true) == 2)
    #expect(PollPace.ticks(unchanged: 9, failures: 0, saving: true) == 8)
    #expect(PollPace.delay(base: .seconds(5), saving: true) == .seconds(10))
}

@Test func processStartIsFetchedOncePerPid() async throws {
    let cache = ProcessStartCache()
    let calls = Mutex(0)
    let fetch: @Sendable (Int32) async throws -> String? = { pid in calls.withLock { $0 += 1 }; return "Thu Dec 10 01:00:00 2026" }
    _ = try await cache.start(7, fetch: fetch)
    _ = try await cache.start(7, fetch: fetch)
    #expect(calls.withLock { $0 } == 1)
    _ = try await cache.start(8, fetch: fetch)
    #expect(calls.withLock { $0 } == 2)
    #expect(cache.forget(7))
    #expect(!cache.forget(7))
    _ = try await cache.start(7, fetch: fetch)
    #expect(calls.withLock { $0 } == 3)
}

@Test func anUnknownStartIsNotCached() async throws {
    let cache = ProcessStartCache()
    let calls = Mutex(0)
    let fetch: @Sendable (Int32) async throws -> String? = { _ in calls.withLock { $0 += 1 }; return "  " }
    _ = try await cache.start(7, fetch: fetch)
    _ = try await cache.start(7, fetch: fetch)
    #expect(calls.withLock { $0 } == 2)
    #expect(!cache.forget(7))
}
