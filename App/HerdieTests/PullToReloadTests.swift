import Testing
import CryptoKit
import Foundation
import HerdieSSH
@testable import Herdie
@testable import HerdieCore

@MainActor
private func makeApp(connect: @escaping AppModel.Connect) throws -> AppModel {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    defaults.set(true, forKey: "herdie.onboardingComplete")
    let configs = MacConfigStore(defaults: defaults)
    configs.add(MacConfig(id: UUID(), name: "m", target: SSHTarget(host: "m", username: "u"), pinnedHostKey: "ssh-ed25519 AAAA"))
    return AppModel(configs: configs, defaults: defaults,
                    keyProvider: { SSHKey.p256(P256.Signing.PrivateKey()) }, connect: connect)
}

@MainActor private func waitConnected(_ app: AppModel) async throws {
    for _ in 0..<500 where app.connectionState != .connected { try await Task.sleep(for: .milliseconds(10)) }
    #expect(app.connectionState == .connected)
}

@MainActor
@Test func pullWhileConnectedResyncsOnTheLiveSession() async throws {
    let mac = RecordingOpener()
    let app = try makeApp { _, _, _, _ in mac }
    app.startConnection()
    try await waitConnected(app)
    let live = app.connection
    await app.refresh()
    #expect(mac.log.all.filter { $0 == "terminal.list" }.count == 1)
    #expect(mac.log.all.filter { $0 == "doc.get" }.count == 2)
    #expect(mac.log.all.filter { $0 == "hello" }.count == 1)   // no new session
    #expect(app.connection === live)
    await app.stopConnection()
}

@MainActor
@Test func pullWhileNotConnectedRestarts() async throws {
    let app = try makeApp { _, _, _, _ in throw ConnectionError.other("down") }
    app.refreshCap = .milliseconds(300)
    app.startConnection()
    let old = try #require(app.connection)
    for _ in 0..<300 {
        if case .reconnecting = app.connectionState { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(app.connectionState?.pullAction == .restart)
    await app.refresh()
    #expect(app.connection !== old)
    await app.stopConnection()
}

@MainActor
@Test func pullEndsWhenTheRestartFails() async throws {
    let app = try makeApp { _, _, _, _ in throw ConnectionError.authRefused }
    app.refreshCap = .seconds(20)
    app.startConnection()
    let start = ContinuousClock.now
    await app.refresh()
    #expect(ContinuousClock.now - start < .seconds(5))
    if case .failed = app.connectionState {} else { Issue.record("expected failed, got \(String(describing: app.connectionState))") }
    await app.stopConnection()
}

@MainActor
@Test func pullEndsAtTheCap() async throws {
    let app = try makeApp { _, _, _, _ in throw ConnectionError.other("down") }
    app.refreshCap = .milliseconds(400)
    app.startConnection()
    let start = ContinuousClock.now
    await app.refresh()
    #expect(ContinuousClock.now - start < .seconds(3))
    await app.stopConnection()
}

@MainActor
@Test func pullWhileConnectingWaitsWithoutRestarting() async throws {
    let mac = RecordingOpener()
    let app = try makeApp { _, _, _, _ in try await Task.sleep(for: .milliseconds(300)); return mac }
    app.startConnection()
    let first = try #require(app.connection)
    #expect(app.connectionState?.pullAction == .wait)
    await app.refresh()
    #expect(app.connection === first)
    #expect(app.connectionState == .connected)
    await app.stopConnection()
}
