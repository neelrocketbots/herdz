import Foundation
import NIOCore
import Testing
@testable import HerdzSSH
@testable import HerdzCore

/// Records every write and the peak number of writes in flight at once.
private actor WriteLog {
    var inFlight = 0
    var peak = 0
    var chunks: [String] = []
    func begin() { inFlight += 1; peak = max(peak, inFlight) }
    func end(_ chunk: String) { inFlight -= 1; chunks.append(chunk) }
}

@Test func concurrentSendsNeverOverlap() async throws {
    let log = WriteLog()
    let writer = SerializedWriter { buffer in
        await log.begin()
        try await Task.sleep(for: .milliseconds(2))   // a slow write: overlap would show here
        await log.end(String(buffer: buffer))
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for i in 0..<40 { group.addTask { try await writer.write(ByteBuffer(string: "line \(i)\n")) } }
        try await group.waitForAll()
    }
    #expect(await log.peak == 1)
    #expect(Set(await log.chunks) == Set((0..<40).map { "line \($0)\n" }))
    writer.finish()
}

@Test func writeAfterFinishFailsClosed() async {
    let writer = SerializedWriter { _ in }
    writer.finish()
    await #expect(throws: HCError.self) { try await writer.write(ByteBuffer(string: "x\n")) }
}

@Test func writeErrorsReachTheCaller() async {
    struct Boom: Error {}
    let writer = SerializedWriter { _ in throw Boom() }
    await #expect(throws: Boom.self) { try await writer.write(ByteBuffer(string: "x\n")) }
    writer.finish()
}

@Test(.timeLimit(.minutes(1))) func readyWaitTimesOut() async {
    let (stream, cont) = AsyncStream<Int>.makeStream()
    let start = ContinuousClock.now
    let result = await firstElement(of: stream, timeout: .milliseconds(50))
    #expect(result == .timedOut)
    #expect(ContinuousClock.now - start >= .milliseconds(50))
    cont.finish()
}

@Test func readyWaitReturnsValueOrEnd() async {
    let (stream, cont) = AsyncStream<Int>.makeStream()
    cont.yield(7)
    #expect(await firstElement(of: stream, timeout: .seconds(5)) == .value(7))
    let (empty, emptyCont) = AsyncStream<Int>.makeStream()
    emptyCont.finish()
    #expect(await firstElement(of: empty, timeout: .seconds(5)) == .ended)
}

/// A cancelled `open` must cancel the exec task, or a late-starting `hc connect` runs unowned.
@Test func cancelledOpenCancelsExec() async {
    let exec = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }   // a slow, late-starting exec
    let (ready, readyOut) = AsyncStream<Int>.makeStream()
    let (lines, linesOut) = AsyncThrowingStream<String, Error>.makeStream()
    let caller = Task {
        try await SSHExecChannel.awaitStart(ready: ready, lines: lines, exec: exec, timeout: .seconds(30))
    }
    caller.cancel()
    let result = await caller.result
    #expect(throws: HCError.self) { try result.get() }
    #expect(exec.isCancelled)
    readyOut.finish(); linesOut.finish()
}

@Test func failedOpenCancelsExecAndSurfacesError() async {
    struct Refused: Error {}
    let exec = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
    let (ready, readyOut) = AsyncStream<Int>.makeStream()
    let (lines, linesOut) = AsyncThrowingStream<String, Error>.makeStream()
    linesOut.finish(throwing: Refused())
    readyOut.finish()
    await #expect(throws: Refused.self) {
        try await SSHExecChannel.awaitStart(ready: ready, lines: lines, exec: exec, timeout: .seconds(30))
    }
    #expect(exec.isCancelled)
}

@Test func timedOutOpenCancelsExec() async {
    let exec = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
    let (ready, readyOut) = AsyncStream<Int>.makeStream()
    let (lines, linesOut) = AsyncThrowingStream<String, Error>.makeStream()
    await #expect(throws: HCError.self) {
        try await SSHExecChannel.awaitStart(ready: ready, lines: lines, exec: exec, timeout: .milliseconds(20))
    }
    #expect(exec.isCancelled)
    readyOut.finish(); linesOut.finish()
}

@Test func startedOpenLeavesExecRunning() async throws {
    let exec = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
    let (ready, readyOut) = AsyncStream<Int>.makeStream()
    let (lines, linesOut) = AsyncThrowingStream<String, Error>.makeStream()
    readyOut.yield(1)
    #expect(try await SSHExecChannel.awaitStart(ready: ready, lines: lines, exec: exec, timeout: .seconds(5)) == 1)
    #expect(!exec.isCancelled)
    exec.cancel(); readyOut.finish(); linesOut.finish()
}

/// SSHExecChannel.close() waits for the exec task this way: on a dead link it may never end.
@Test(.timeLimit(.minutes(1))) func boundedWaitGivesUpOnAStuckTask() async {
    let (never, release) = AsyncStream<Void>.makeStream()
    let stuck = Task { for await _ in never {} }
    let started = ContinuousClock.now
    #expect(await waitBounded(for: stuck, timeout: .milliseconds(50)) == false)
    // Far under the 5 s the next wait allows: it gave up on its own timeout. Loose for slow CI machines.
    #expect(ContinuousClock.now - started < .seconds(4))
    release.finish()
    #expect(await waitBounded(for: Task {}, timeout: .seconds(5)) == true)
}
