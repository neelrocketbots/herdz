import Foundation
import NIOCore
import Testing
@testable import HerdleSSH
@testable import HerdleCore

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

@Test func readyWaitTimesOut() async {
    let (stream, cont) = AsyncStream<Int>.makeStream()
    let start = ContinuousClock.now
    let result = await firstElement(of: stream, timeout: .milliseconds(50))
    #expect(result == .timedOut)
    #expect(ContinuousClock.now - start < .seconds(2))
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
