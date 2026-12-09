import Foundation
import Testing
@testable import HerdieCore

@MainActor
struct ConnectionControllerTests {
    let fast = ConnectionController.Timing(heartbeatTimeout: .milliseconds(300), backoff: [.milliseconds(10)], closeGrace: .milliseconds(100))
    /// Heartbeat timeout longer than any wait in the test, so only the behaviour under test can end a session.
    let slowHeartbeat = ConnectionController.Timing(heartbeatTimeout: .seconds(30), backoff: [.milliseconds(10)])

    @Test func connectsAndLoadsSnapshot() async throws {
        let opener = FakeOpener(terminals: [try Fixture.json("terminal-claude.json")])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        #expect(store.agents.map(\.address) == ["t16"])
        #expect(c.hcVersion == "0.1.23")
        #expect(opener.openCount == 3)
        await c.disconnect()
        #expect(c.state == .idle)
    }

    @Test func configDirsFoundAtConnectAreKnown() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        #expect(c.configDirs?.known == [])                 // the fake Mac lists none: none, not unknown
        await c.disconnect()
    }

    @Test func failedConfigDirDiscoveryIsUnknownNotNone() async throws {
        let opener = FakeOpener(terminals: [])
        opener.failing = ["machine.exec"]
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        let dirs = try #require(c.configDirs)
        #expect(dirs.known == nil)
        // Just tried at connect: the chat gets a short error rather than "no session".
        await #expect(throws: ActionError.other(ConfigDirectories.failedMessage)) { try await dirs.locate(pid: 7, files: MapFiles(files: [:])) }
        await c.disconnect()
    }

    @Test func appliesEventsFromEventsChannel() async throws {
        let opener = FakeOpener(terminals: [try Fixture.json("terminal-claude.json")])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"event","params":{"type":"status","terminal":"t16","seq":11,"data":{"status":{"app":"claude-code","state":"blocked"}}}}"#)
        try await waitUntil { store.groups.needsYou.count == 1 }
        await c.disconnect()
    }

    @Test func tooOldHcFailsWithoutRetry() async throws {
        let opener = FakeOpener(version: "0.1.20", terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { if case .failed = c.state { return true } else { return false } }
        #expect(c.state == .failed(.hcTooOld("0.1.20")))
        try await Task.sleep(for: .milliseconds(50))
        #expect(opener.openCount == 1)
    }

    @Test func missingHeartbeatReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        try await opener.waitForOpens(6)          // second session opened after ~300 ms of silence
        try await waitUntil { c.state == .connected }
        await c.disconnect()
    }

    @Test func heartbeatsKeepItAlive() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        for i in 0..<8 {
            opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":\#(10 + i)}}"#)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(opener.openCount == 3)
        await c.disconnect()
    }

    @Test func eventsChannelEndingReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(1).end()
        try await opener.waitForOpens(6)
        await c.disconnect()
    }

    @Test func sessionEndClosesEveryClientAndShutsDownOpener() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        #expect(c.requests != nil)
        opener.channel(1).end()
        try await opener.waitForOpens(6)
        #expect(opener.shutdownCount >= 1)
        #expect((0..<3).allSatisfy { opener.channel($0).isClosed })
        await c.disconnect()
        #expect(c.state == .idle)
        #expect(c.requests == nil)
        #expect(opener.shutdownCount == opener.openCount / 3)
        #expect(opener.allChannels.allSatisfy { $0.isClosed })
    }

    @Test func reconnectsWithAttemptCountAndResetsAfterSuccess() async throws {
        // Second backoff step is long: if attempt did not reset after a successful connect,
        // the second drop would wait 30 s and the test would time out.
        let timing = ConnectionController.Timing(heartbeatTimeout: .seconds(5), backoff: [.milliseconds(150), .seconds(30)])
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: timing, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(1).end()
        try await waitUntil { c.state == .reconnecting(attempt: 1, lastError: nil) }
        try await opener.waitForOpens(6)
        try await waitUntil { c.state == .connected }
        opener.channel(4).end()
        try await waitUntil { c.state == .reconnecting(attempt: 1, lastError: nil) }
        try await opener.waitForOpens(9)
        try await waitUntil { c.state == .connected }
        await c.disconnect()
    }

    @Test func missedWithoutSnapshotReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"missed","params":{}}"#)
        try await opener.waitForOpens(6)
        await c.disconnect()
    }

    @Test func missedWithSnapshotKeepsSession() async throws {
        let opener = FakeOpener(terminals: [])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        let t = try Fixture.json("terminal-claude.json").serialized()
        opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"missed","params":{"seq":50,"terminals":["# + t + #"]}}"#)
        try await waitUntil { store.agents.count == 1 }
        #expect(opener.openCount == 3)
        await c.disconnect()
    }

    @Test(.timeLimit(.minutes(1))) func stalledSetupTimesOutAndRetries() async throws {
        let opener = FakeOpener(terminals: [])
        opener.silent = ["doc.get"]
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await opener.waitForOpens(3)
        #expect(c.state == .connecting)
        try await waitUntil { c.state == .reconnecting(attempt: 1, lastError: .other("Mac didn't answer in time.")) }   // after ~heartbeatTimeout
        try await opener.waitForOpens(6)
        #expect(opener.channel(0).isClosed)
        await c.disconnect()                                             // returns although doc.get is stuck
        #expect(c.state == .idle)
        #expect(c.requests == nil)
    }

    @Test(.timeLimit(.minutes(1))) func halfOpenDuringLayoutRefreshStillReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.silent = ["doc.get"]
        opener.channel(2).receive(#"{"jsonrpc":"2.0","method":"event","params":{"type":"doc","seq":11}}"#)
        try await waitUntil { opener.channel(0).sent.filter { $0.contains(#""doc.get""#) }.count == 2 }
        let started = ContinuousClock.now
        try await opener.waitForOpens(6)                                 // no heartbeats → watchdog fires
        #expect(ContinuousClock.now - started < .milliseconds(1500))
        #expect((0..<3).allSatisfy { opener.channel($0).isClosed })
        await c.disconnect()
        #expect(c.state == .idle)
    }

    @Test(.timeLimit(.minutes(1))) func reconnectDuringDisconnectEndsConnected() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.holdShutdown = true
        let first = Task { await c.disconnect() }
        try await waitUntil { opener.shutdownCount == 1 }               // disconnect() is now suspended
        c.connect()
        // The new session is fully up while the old disconnect() is still suspended in shutdown.
        try await waitUntil { c.state == .connected && c.requests != nil && opener.openCount == 6 }
        opener.holdShutdown = false
        await first.value
        try await Task.sleep(for: .milliseconds(50))
        #expect(c.state == .connected)
        #expect(c.requests != nil)
        await c.disconnect()
        #expect(c.state == .idle)
    }

    /// A dead link: closing a channel never returns. The controller must still leave .connected
    /// promptly after the heartbeat timeout, shut the opener down, and build a new session.
    @Test(.timeLimit(.minutes(1))) func hangingChannelCloseStillReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        opener.hangClose = true
        defer { opener.hangClose = false }
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        let started = ContinuousClock.now
        try await waitUntil { if case .reconnecting = c.state { return true } else { return false } }
        #expect(ContinuousClock.now - started < .milliseconds(800))
        #expect(c.requests == nil)
        try await opener.waitForOpens(6)
        #expect(opener.shutdownCount >= 1)
        try await waitUntil { c.state == .connected }
        opener.hangClose = false
        await c.disconnect()
        #expect(c.state == .idle)
    }

    @Test(.timeLimit(.minutes(1))) func stalledSetupWithHangingCloseStillRetries() async throws {
        let opener = FakeOpener(terminals: [])
        opener.silent = ["doc.get"]
        opener.hangClose = true
        defer { opener.hangClose = false }
        let c = ConnectionController(store: HerdrStore(), timing: fast, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await opener.waitForOpens(3)
        try await waitUntil { if case .reconnecting = c.state { return true } else { return false } }
        try await opener.waitForOpens(6)
        #expect(opener.shutdownCount >= 1)
        opener.hangClose = false
        await c.disconnect()
        #expect(c.state == .idle)
    }

    @Test func missedOnDocChannelRefreshesLayout() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: slowHeartbeat, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        let docGets = { opener.channel(0).sent.filter { $0.contains(#""doc.get""#) }.count }
        #expect(docGets() == 1)
        opener.channel(2).receive(#"{"jsonrpc":"2.0","method":"missed","params":{}}"#)
        try await waitUntil { docGets() == 2 }
        #expect(opener.openCount == 3)
        await c.disconnect()
    }

    /// The requests channel dying must end the session at once, not wait for the heartbeat timeout.
    @Test(.timeLimit(.minutes(1))) func requestsChannelEndingReconnects() async throws {
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: slowHeartbeat, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(0).end()
        try await opener.waitForOpens(6)
        try await waitUntil { c.state == .connected }
        await c.disconnect()
    }

    @Test(.timeLimit(.minutes(1))) func reconnectingCarriesLastError() async throws {
        let timing = ConnectionController.Timing(heartbeatTimeout: .seconds(5), backoff: [.seconds(30)])
        let opener = FakeOpener(terminals: [])
        let failures = Counter()
        let c = ConnectionController(store: HerdrStore(), timing: timing, makeOpener: {
            if failures.next() == 0 { throw ConnectionError.unreachable }
            return opener
        }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .reconnecting(attempt: 1, lastError: .unreachable) }
        #expect(c.state.lastError?.message == "Can't reach Mac. Is Tailscale on?")
        await c.disconnect()
    }

    @Test(.timeLimit(.minutes(1))) func droppedSessionReconnectsWithoutError() async throws {
        let timing = ConnectionController.Timing(heartbeatTimeout: .seconds(5), backoff: [.seconds(30)])
        let opener = FakeOpener(terminals: [])
        let c = ConnectionController(store: HerdrStore(), timing: timing, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        opener.channel(1).end()
        try await waitUntil { c.state == .reconnecting(attempt: 1, lastError: nil) }
        await c.disconnect()
    }

    @Test func probeReportsCounts() async throws {
        let opener = FakeOpener(terminals: [try Fixture.json("terminal-claude.json"), try Fixture.json("terminal-shell.json")])
        let report = try await ConnectionProbe.run(opener: opener)
        #expect(report == ProbeReport(hcVersion: "0.1.23", terminalCount: 2, agentCount: 1, sessionsFound: 0))
    }

    @Test func errorMapping() {
        #expect(ConnectionError.from(HCError.exited(code: 127, stderr: "zsh: command not found: hc")) == .hcNotFound)
        #expect(ConnectionError.from(ConnectionError.authRefused) == .authRefused)
        #expect(ConnectionError.hcTooOld("0.1.2").message == "Herdr on your Mac is hc 0.1.2; Herdie needs 0.1.23 or newer.")
        #expect(ConnectionError.authRefused.message == "Your Mac didn't accept this iPhone's key.")
        #expect(ConnectionError.unreachable.message == "Can't reach Mac. Is Tailscale on?")
        #expect(ConnectionError.authRefused.isFatal)
        #expect(!ConnectionError.unreachable.isFatal)
        #expect(ConnectionError.keyUnavailable.isFatal)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    /// Returns the current value, then increments it.
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
    func peek() -> Int { lock.withLock { value } }
}
