import Foundation
import HerdleCore
import HerdleSSH
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    let configs: MacConfigStore
    let store = HerdrStore()
    private(set) var connection: ConnectionController?
    private(set) var key: SSHKey?
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?

    /// Seams so tests can exercise `opener(for:)` without Keychain or a real SSH connection.
    typealias KeyProvider = @MainActor () throws -> SSHKey
    typealias Connect = @Sendable (
        SSHTarget, SSHKey, _ pinnedHostKey: String?, _ onHostKey: @escaping @Sendable (String) -> Void
    ) async throws -> any HCChannelOpener
    @ObservationIgnored private let keyProvider: KeyProvider
    @ObservationIgnored private let connect: Connect

    init(
        configs: MacConfigStore = MacConfigStore(),
        keyProvider: @escaping KeyProvider = { try KeyStore.loadOrCreate() },
        connect: @escaping Connect = { target, key, pinned, onHostKey in
            try await SSHHCOpener.connect(
                target: target,
                auth: key.authenticationMethod(username: target.username),
                pinnedHostKey: pinned,
                onHostKey: onHostKey
            )
        }
    ) {
        self.configs = configs
        self.keyProvider = keyProvider
        self.connect = connect
        let saved = UserDefaults.standard.dictionary(forKey: "herdle.lastSeenTurn") as? [String: Int] ?? [:]
        store.lastSeenTurn = saved.mapValues { UInt64($0) }
        onboardingComplete = UserDefaults.standard.bool(forKey: "herdle.onboardingComplete")
    }

    /// Set only by "Open Herdle" on the Checking screen — pinning the host key mid-check must not switch screens.
    private(set) var onboardingComplete: Bool
    var isOnboarded: Bool { onboardingComplete && configs.current?.pinnedHostKey != nil }

    func finishOnboarding() {
        onboardingComplete = true
        UserDefaults.standard.set(true, forKey: "herdle.onboardingComplete")
        startConnection()
    }

    func ensureKey() throws -> SSHKey {
        if let key { return key }
        let k = try keyProvider()
        key = k
        return k
    }

    /// Pins the host key on first sight; later sightings must match (enforced by the validator).
    func opener(for mac: MacConfig) -> @Sendable () async throws -> any HCChannelOpener {
        let key = try? ensureKey()
        let configs = configs
        let connect = connect
        return {
            guard let key else { throw ConnectionError.other("No SSH key") }
            // Read the pin at each connect: after first-connect TOFU pinning, reconnects must enforce it.
            let pinned = await MainActor.run {
                configs.macs.first { $0.id == mac.id }?.pinnedHostKey
            }
            return try await connect(mac.target, key, pinned) { seen in
                Task { @MainActor in self.pinHostKeyIfNeeded(macID: mac.id, seen: seen) }
            }
        }
    }

    func startConnection() {
        guard connection == nil, let mac = configs.current else { return }
        let c = ConnectionController(store: store, makeOpener: opener(for: mac), mapError: SSHErrorMapping.map)
        connection = c
        c.connect()
    }

    func stopConnection() async {
        // Detach first so a foreground return during the await can start a fresh connection.
        let old = connection
        connection = nil
        await old?.disconnect()
    }

    /// The saved config for this target, or a new one (added and made current). Never duplicates per target.
    func macConfig(for target: SSHTarget) -> MacConfig {
        if let existing = configs.macs.first(where: { $0.target == target }) {
            if configs.current?.id != existing.id { configs.select(existing.id) }
            return existing
        }
        let mac = MacConfig(id: UUID(), name: target.host, target: target, pinnedHostKey: nil)
        configs.add(mac)
        return mac
    }

    /// Trust on first use: records the key only if none is pinned yet.
    func pinHostKeyIfNeeded(macID: UUID, seen: String) {
        guard var m = configs.macs.first(where: { $0.id == macID }), m.pinnedHostKey == nil else { return }
        m.pinnedHostKey = seen
        configs.update(m)
    }

    func markSeen(_ id: String) {
        store.markSeen(id)
        UserDefaults.standard.set(store.lastSeenTurn.mapValues { Int($0) }, forKey: "herdle.lastSeenTurn")
    }

    /// Foreground: connect. Background: disconnect after ~5 s so quick app switches keep the session.
    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            backgroundTask?.cancel()
            backgroundTask = nil
            if isOnboarded { startConnection() }
        case .background:
            backgroundTask = Task {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await stopConnection()
            }
        default:
            break
        }
    }
}
