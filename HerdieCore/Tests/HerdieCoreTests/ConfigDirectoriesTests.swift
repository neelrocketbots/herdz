import Foundation
import Synchronization
import Testing
@testable import HerdieCore

/// A clock the test moves, and a discovery that answers from a list (an error fails it) and counts calls.
private final class Discovery: Sendable {
    let answers: Mutex<[Result<[String], Error>]>
    let calls = Mutex(0)
    let clock = Mutex(ContinuousClock.now)
    init(_ answers: [Result<[String], Error>]) { self.answers = Mutex(answers) }
    func advance(_ d: Duration) { clock.withLock { $0 += d } }

    func dirs(known: [String]?) -> ConfigDirectories {
        ConfigDirectories(known: known, discover: {
            self.calls.withLock { $0 += 1 }
            return try self.answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }.get()
        }, now: { self.clock.withLock { $0 } })
    }
}

private struct Boom: Error {}
private let session = #"{"pid":7,"sessionId":"s1","cwd":"/r"}"#

@Test func knownDirsAreUsedWithoutAsking() async throws {
    let d = Discovery([.success(["/x"])])
    #expect(try await d.dirs(known: ["/c"]).current() == ["/c"])
    #expect(d.calls.withLock { $0 } == 0)
}

@Test func failedDiscoveryIsUnknownAndTriedAgainOnDemand() async throws {
    let d = Discovery([.failure(Boom()), .success(["/c"])])
    let dirs = d.dirs(known: nil)                          // the connection's discovery failed
    #expect(dirs.known == nil)
    await #expect(throws: ActionError.other(ConfigDirectories.failedMessage)) { try await dirs.current() }
    // Within the retry interval: the same error, no new call.
    await #expect(throws: ActionError.self) { try await dirs.current() }
    #expect(d.calls.withLock { $0 } == 1)
    d.advance(ConfigDirectories.retryInterval)
    #expect(try await dirs.current() == ["/c"])
    #expect(dirs.known == ["/c"])
}

@Test func noDirsIsNoneNotAnError() async throws {
    let d = Discovery([.success([])])
    let dirs = d.dirs(known: [])
    #expect(try await dirs.current() == [])                // asked again: none were found at connect
    #expect(try await dirs.current() == [])                // within the interval: not asked again
    #expect(d.calls.withLock { $0 } == 1)
}

@Test func aPidNotFoundLooksForNewConfigDirs() async throws {
    // ~/.claude2 appeared after connecting, and the session lives there.
    let d = Discovery([.success(["/c", "/c2"])])
    let files = MapFiles(files: ["/c2/sessions/7.json": session])
    let dirs = d.dirs(known: ["/c"])
    d.advance(ConfigDirectories.retryInterval)
    let ref = try await dirs.locate(pid: 7, files: files)
    #expect(ref?.configDir == "/c2")
    #expect(dirs.known == ["/c", "/c2"])
    // Still missing, and just looked: not asked again.
    #expect(try await dirs.locate(pid: 8, files: files) == nil)
    #expect(d.calls.withLock { $0 } == 1)
}

@Test func aFailedRediscoveryKeepsTheKnownDirs() async throws {
    let d = Discovery([.failure(Boom())])
    let dirs = d.dirs(known: ["/c"])
    d.advance(ConfigDirectories.retryInterval)
    #expect(try await dirs.locate(pid: 7, files: MapFiles(files: [:])) == nil)
    #expect(dirs.known == ["/c"])
}
