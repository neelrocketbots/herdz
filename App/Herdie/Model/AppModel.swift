import Foundation
import HerdieCore
import HerdieSSH
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppModel {
    let configs: MacConfigStore
    let store = HerdrStore()
    private(set) var connection: ConnectionController?
    private(set) var key: SSHKey?
    /// Kept across reconnects (ChatDeps reads the live connection per call); reset when the Mac changes.
    @ObservationIgnored private var chatModels: [String: ChatModel] = [:]
    @ObservationIgnored private var chatModelsMacID: UUID?
    /// Saved transcripts (Library/Caches/Transcripts), shared by every chat.
    @ObservationIgnored private let transcriptCache = TranscriptCache(storage: DirectoryCacheStorage.caches())
    /// The delayed disconnect after going to background.
    @ObservationIgnored private var pendingStop: Task<Void, Never>?
    @ObservationIgnored private var backgroundedAt: ContinuousClock.Instant?
    /// Keeps iOS from suspending the app before `pendingStop` runs.
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    /// How long a backgrounded app keeps its connection (quick app switches keep the session).
    nonisolated static let backgroundGrace: Duration = .seconds(5)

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
        let saved = UserDefaults.standard.dictionary(forKey: "herdie.lastSeenTurn") as? [String: Int] ?? [:]
        store.lastSeenTurn = saved.mapValues { UInt64($0) }
        onboardingComplete = UserDefaults.standard.bool(forKey: "herdie.onboardingComplete")
    }

    /// Set only by "Open Herdie" on the Checking screen — pinning the host key mid-check must not switch screens.
    private(set) var onboardingComplete: Bool
    var isOnboarded: Bool { onboardingComplete && configs.current?.pinnedHostKey != nil }

    func finishOnboarding() {
        onboardingComplete = true
        UserDefaults.standard.set(true, forKey: "herdie.onboardingComplete")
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
            guard let key else { throw ConnectionError.keyUnavailable }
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

    /// "Try again" after a failure, and a stale connection on return: a fresh controller.
    func restartConnection() async {
        await stopConnection()
        startConnection()
    }

    func stopConnection() async {
        // Detach first so a foreground return during the await can start a fresh connection.
        let old = connection
        connection = nil
        await old?.disconnect()
    }

    func chatModel(for terminalID: String) -> ChatModel {
        // Another Mac's terminals are not this Mac's: start over when the target changes.
        if chatModelsMacID != configs.currentID {
            chatModels.removeAll()
            // Saved transcripts belong to the previous Mac. (Not on the first call: nothing to forget yet.)
            if chatModelsMacID != nil { let cache = transcriptCache; Task { await cache.clear() } }
            chatModelsMacID = configs.currentID
        }
        if let m = chatModels[terminalID] { return m }
        let m = ChatModel(terminalID: terminalID, store: store, deps: chatDeps())
        chatModels[terminalID] = m
        return m
    }

    private func chatDeps() -> ChatDeps {
        // Read the connection when each call runs: a model made before connecting (or across a restart) stays live.
        ChatDeps(
            locate: { [weak self] pid in
                guard let connection = await self?.connection, let client = await connection.requests else { return nil }
                let dirs = await connection.configDirs
                return try await SessionLocator(configDirs: dirs, files: HCFileReader(client: client)).locate(pid: pid)
            },
            source: LiveTranscriptSource { [weak self] in await self?.connection?.requests },
            send: { [weak self] t, text in try await Self.actions(self).reply(terminal: t, text: text) },
            stop: { [weak self] t in try await Self.actions(self).stop(terminal: t) },
            approve: { [weak self] t, d, id, pending in
                try await Self.actions(self).approve(terminal: t, decision: d, expectedToolUseID: id, currentPending: pending)
            },
            cache: transcriptCache,
            files: FilePreviewDeps(
                source: LiveTranscriptSource { [weak self] in await self?.connection?.requests },
                runner: LiveCommandRunner { [weak self] in await self?.connection?.requests }
            )
        )
    }

    private static func actions(_ model: AppModel?) async throws -> AgentActions {
        guard let client = await model?.connection?.requests else { throw ActionError.unavailable }
        return AgentActions(client: client)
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
        UserDefaults.standard.set(store.lastSeenTurn.mapValues { Int($0) }, forKey: "herdie.lastSeenTurn")
    }

    /// On return to the foreground, whether to replace the connection rather than keep it:
    /// after `backgroundGrace` the stop has run or iOS froze the app mid-session (the link is likely dead),
    /// and a connection that isn't `.connected` deserves a fresh attempt instead of its backoff.
    /// No connection (`state` nil) needs only a plain start.
    nonisolated static func shouldRestart(backgroundedAt: ContinuousClock.Instant?, now: ContinuousClock.Instant, state: ConnectionState?) -> Bool {
        guard let backgroundedAt, let state else { return false }
        return now - backgroundedAt >= backgroundGrace || state != .connected
    }

    /// Foreground: connect. Background: disconnect after ~5 s so quick app switches keep the session.
    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            let away = backgroundedAt
            backgroundedAt = nil
            pendingStop?.cancel()
            pendingStop = nil
            endBackgroundTask()
            guard isOnboarded else { return }
            if Self.shouldRestart(backgroundedAt: away, now: .now, state: connection?.state) {
                Task { await restartConnection() }
            } else {
                startConnection()
            }
        case .background:
            backgroundedAt = .now
            scheduleBackgroundStop()
        default:
            break
        }
    }

    private func scheduleBackgroundStop() {
        pendingStop?.cancel()
        endBackgroundTask()
        // A plain sleep is suspended with the app; the background task keeps it running.
        let id = UIApplication.shared.beginBackgroundTask(withName: "Disconnect from Mac") { [weak self] in
            self?.endBackgroundTask()
        }
        backgroundTaskID = id
        pendingStop = Task {
            try? await Task.sleep(for: Self.backgroundGrace)
            if !Task.isCancelled { await stopConnection() }
            endBackgroundTask(id)
        }
    }

    /// Ends `id` (default: the current one) if it is still the current background task.
    private func endBackgroundTask(_ id: UIBackgroundTaskIdentifier? = nil) {
        let id = id ?? backgroundTaskID
        guard id != .invalid, id == backgroundTaskID else { return }
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }
}
