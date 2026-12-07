import Testing
import CryptoKit
import Foundation
import Synchronization
import HerdieSSH
@testable import Herdie
@testable import HerdieCore

private let wifi = NetworkPath(satisfied: true, interfaces: ["wifi"])
private let cell = NetworkPath(satisfied: true, interfaces: ["cellular"])
private let down = NetworkPath(satisfied: false, interfaces: [])

/// An onboarded-or-not app with one pinned Mac whose connections always fail, so they sit in `.reconnecting`.
@MainActor private func makeApp(onboarded: Bool = true) throws -> AppModel {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    if onboarded { defaults.set(true, forKey: "herdie.onboardingComplete") }
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    return AppModel(configs: configs, defaults: defaults,
                    keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                    connect: { _, _, _, _ in throw ConnectionError.other("down") })
}

/// Connects fail; the first call at once, later ones only after `slow`, ignoring cancellation, so stopping a
/// connection mid-attempt takes that long.
private final class SlowConnects: Sendable {
    let calls = Mutex(0)
    let slow: Duration
    init(slow: Duration) { self.slow = slow }
    func connect() async throws -> any HCChannelOpener {
        let n = calls.withLock { $0 += 1; return $0 }
        if n > 1 { let end = ContinuousClock.now + slow; while ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) } }
        throw ConnectionError.other("down")
    }
}

@MainActor private func makeSlowApp(_ stub: SlowConnects) throws -> AppModel {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    return AppModel(configs: configs, defaults: defaults,
                    keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                    connect: { _, _, _, _ in try await stub.connect() })
}

/// Waits for the first connection's second attempt (after its 1 s backoff), which then holds for `slow`.
@MainActor private func waitSlowAttempt(_ stub: SlowConnects) async throws {
    for _ in 0..<400 where stub.calls.withLock({ $0 }) < 2 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(stub.calls.withLock { $0 } >= 2)
}

@MainActor private func waitReconnecting(_ c: ConnectionController) async throws {
    for _ in 0..<300 {
        if case .reconnecting = c.state { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("never reached .reconnecting: \(c.state)")
}

@MainActor private func quiet() -> AsyncStream<NetworkPath> { AsyncStream { _ in } }

@MainActor @Test func pathChangeWhileReconnectingStartsAFreshConnection() async throws {
    let app = try makeApp()
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    await app.pathSettled(wifi, now: .now)       // the first path: recorded
    #expect(app.connection === first)
    await app.pathSettled(cell, now: .now)
    #expect(app.connection !== first)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func pathChangesBeforeOnboardingDoNothing() async throws {
    let app = try makeApp(onboarded: false)
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    await app.pathSettled(wifi, now: .now)
    await app.pathSettled(cell, now: .now)
    #expect(app.connection === first)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func aChangeInsideTheGapRestartsOnceTheGapEnds() async throws {
    let app = try makeApp()
    app.pathMinimumGap = .milliseconds(300)
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    let t0 = ContinuousClock.now
    await app.pathSettled(down, now: t0)
    await app.pathSettled(wifi, now: t0)         // back from no network: restart
    let second = try #require(app.connection)
    #expect(second !== first)
    try await waitReconnecting(second)
    await app.pathSettled(cell, now: t0 + .milliseconds(100))   // inside the gap: deferred, not dropped
    #expect(app.connection === second)
    for _ in 0..<300 where app.connection === second || app.connection == nil { try await Task.sleep(for: .milliseconds(10)) }
    let third = try #require(app.connection)
    #expect(third !== second)
    try await Task.sleep(for: .milliseconds(900))
    #expect(app.connection === third)            // exactly one more
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func theLastPathSurvivesABriefBackground() async throws {
    let app = try makeApp()
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    await app.pathSettled(wifi, now: .now)
    app.stopWatchingNetwork()
    app.startWatchingNetwork(quiet)
    await app.pathSettled(cell, now: .now)       // compared with the pre-background wifi
    #expect(app.connection !== first)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func aNewerPathWithinTheSettleCancelsThePendingOne() async throws {
    let app = try makeApp()
    app.pathSettleDelay = .milliseconds(500)
    app.startConnection()
    let (stream, paths) = AsyncStream<NetworkPath>.makeStream()
    app.startWatchingNetwork { stream }
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    paths.yield(wifi)
    try await Task.sleep(for: .milliseconds(1200))
    paths.yield(cell)
    try await Task.sleep(for: .milliseconds(40))
    paths.yield(wifi)                            // flapped back: the cellular one never settles
    try await Task.sleep(for: .milliseconds(1200))
    #expect(app.connection === first)
    paths.yield(cell)
    for _ in 0..<300 where app.connection === first || app.connection == nil { try await Task.sleep(for: .milliseconds(10)) }
    let second = try #require(app.connection)
    #expect(second !== first)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(app.connection === second)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func startingTheWatcherTwiceKeepsTheFirstStream() async throws {
    let app = try makeApp()
    var asked = 0
    app.startWatchingNetwork { asked += 1; return quiet() }
    app.startWatchingNetwork { asked += 1; return quiet() }
    #expect(asked == 1)
    app.stopWatchingNetwork()
}

@MainActor @Test func aRestartStillStartsWhenAnotherPathArrivesDuringTheStop() async throws {
    let stub = SlowConnects(slow: .milliseconds(800))
    let app = try makeSlowApp(stub)
    app.pathSettleDelay = .milliseconds(50)
    app.startConnection()
    let (stream, paths) = AsyncStream<NetworkPath>.makeStream()
    app.startWatchingNetwork { stream }
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    paths.yield(wifi)
    try await Task.sleep(for: .milliseconds(200))
    try await waitSlowAttempt(stub)
    paths.yield(cell)
    for _ in 0..<200 where app.connection === first { try await Task.sleep(for: .milliseconds(10)) }
    #expect(app.connection == nil)               // the restart is suspended in the stop
    paths.yield(NetworkPath(satisfied: true, interfaces: ["cellular", "wifi"]))   // cancels the settle that runs it
    for _ in 0..<300 where app.connection == nil { try await Task.sleep(for: .milliseconds(10)) }
    let second = try #require(app.connection)
    #expect(second !== first)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

@MainActor @Test func aRestartInFlightDoesNotStartAfterTheWatcherStops() async throws {
    let stub = SlowConnects(slow: .milliseconds(800))
    let app = try makeSlowApp(stub)
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    await app.pathSettled(wifi, now: .now)
    try await waitSlowAttempt(stub)
    let restart = Task { await app.pathSettled(cell, now: .now) }
    for _ in 0..<200 where app.connection === first { try await Task.sleep(for: .milliseconds(10)) }
    #expect(app.connection == nil)               // suspended in stopConnection
    app.stopWatchingNetwork()                    // backgrounded meanwhile
    await restart.value
    #expect(app.connection == nil)
}

/// Two pinned Macs, `a` current; every connect records the host it went to, then behaves as `stub`.
@MainActor private func makeTwoMacSlowApp(_ stub: SlowConnects, hosts: MethodLog) throws -> (AppModel, MacConfig) {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "a", target: SSHTarget(host: "a", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    let b = MacConfig(id: UUID(), name: "b", target: SSHTarget(host: "b", username: "u"), pinnedHostKey: "ssh-ed25519 BBBB")
    configs.add(b, makeCurrent: false)
    let app = AppModel(configs: configs, defaults: defaults,
                       keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) },
                       connect: { target, _, _, _ in
                           hosts.append(target.host)
                           return try await stub.connect()
                       })
    return (app, b)
}

/// A return to the foreground while a switch waits on the old Mac's slow stop must not reconnect to the old Mac.
@MainActor @Test func aForegroundReturnDuringASwitchConnectsOnlyToTheNewMac() async throws {
    let stub = SlowConnects(slow: .milliseconds(800))
    let hosts = MethodLog()
    let (app, b) = try makeTwoMacSlowApp(stub, hosts: hosts)
    app.startConnection()
    app.startWatchingNetwork(quiet)              // so the foreground return starts no real path watcher
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    try await waitSlowAttempt(stub)
    let switching = Task { await app.switchMac(to: b.id) }
    for _ in 0..<200 where app.connection != nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(app.connection == nil)               // suspended in the stop
    let before = hosts.all.count
    app.scenePhaseChanged(.active)
    await switching.value
    #expect(app.configs.currentID == b.id)
    let c = try #require(app.connection)
    for _ in 0..<200 where hosts.all.count == before { try await Task.sleep(for: .milliseconds(5)) }
    #expect(Array(hosts.all.dropFirst(before)) == ["b"])
    #expect(app.connection === c)
    app.stopWatchingNetwork()
    await app.stopConnection()
}

/// The same during a forget of the only Mac: nothing connected is carried into onboarding.
@MainActor @Test func aForegroundReturnDuringAForgetLeavesNoConnection() async throws {
    let stub = SlowConnects(slow: .milliseconds(800))
    let app = try makeSlowApp(stub)
    app.startConnection()
    app.startWatchingNetwork(quiet)
    let first = try #require(app.connection)
    try await waitReconnecting(first)
    try await waitSlowAttempt(stub)
    let forgetting = Task { await app.forgetCurrentMac() }
    for _ in 0..<200 where app.connection != nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(app.connection == nil)
    app.scenePhaseChanged(.active)
    await forgetting.value
    #expect(!app.isOnboarded)
    #expect(app.connection == nil)
    app.stopWatchingNetwork()
    await app.stopConnection()
}
