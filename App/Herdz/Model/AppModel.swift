import Foundation
import HerdzCore
import HerdzSSH
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppModel {
    let configs: MacConfigStore
    let store = HerdrStore()
    /// Settings. On the same defaults as the rest of the model (tests pass their own suite).
    let preferences: Preferences
    /// Banners for other agents; follows the store from the first connection on.
    let banners = AgentBanners()
    /// Lives for the app's lifetime: started once, never cancelled.
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    private(set) var connection: ConnectionController?
    /// What screens show for the link to the Mac.
    var connectionState: ConnectionState? { previewConnectionState ?? connection?.state }
    /// DEBUG screenshot previews only: reported instead of the live state.
    var previewConnectionState: ConnectionState?
    /// What Settings shows for Herdr's version; the preview override wins.
    var hcVersion: String? { previewHcVersion ?? connection?.hcVersion }
    var previewHcVersion: String?
    private(set) var key: SSHKey?
    /// Bumped each time the current Mac changes (switch or forget): open screens belong to the old one.
    private(set) var macGeneration = 0
    /// Kept across reconnects (ChatDeps reads the live connection per call); reset when the Mac changes.
    @ObservationIgnored private var chatModels: [String: ChatModel] = [:]
    @ObservationIgnored private var chatModelsMacID: UUID?
    /// The most recently opened chats; older ones are dropped (each holds a transcript).
    @ObservationIgnored private var recentChats = RecentKeys<String>(capacity: AppModel.keptChats)
    nonisolated static let keptChats = 5
    /// Saved transcripts (Library/Caches/Transcripts), shared by every chat.
    @ObservationIgnored private let transcriptCache: TranscriptCache
    /// The delayed disconnect after going to background.
    @ObservationIgnored private var pendingStop: Task<Void, Never>?
    @ObservationIgnored private var backgroundedAt: ContinuousClock.Instant?
    /// Keeps iOS from suspending the app before `pendingStop` runs.
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var pathTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var lastPath: NetworkPath?
    @ObservationIgnored private var lastPathRestart: ContinuousClock.Instant?
    /// `stopConnection`s still awaiting the old connection (a path change must not start one meanwhile).
    @ObservationIgnored private var stopsInFlight = 0
    /// A switch or forget is under way: nothing connects (a foreground return would reach the old Mac).
    @ObservationIgnored private var changingMac = false
    @ObservationIgnored private var pendingPathCheck: Task<Void, Never>?
    @ObservationIgnored private var pendingBaseline: NetworkPath?
    @ObservationIgnored var pathSettleDelay = PathReconnect.settle
    @ObservationIgnored var pathMinimumGap = PathReconnect.minimumGap

    /// How long a backgrounded app keeps its connection (quick app switches keep the session).
    nonisolated static let backgroundGrace: Duration = .seconds(5)

    /// Seams so tests can exercise `opener(for:)` without Keychain or a real SSH connection.
    typealias KeyProvider = @MainActor () throws -> SSHKey
    typealias Connect = @Sendable (
        SSHTarget, SSHKey, _ pinnedHostKey: String?, _ onHostKey: @escaping @Sendable (String) -> Void
    ) async throws -> any HCChannelOpener
    @ObservationIgnored private let keyProvider: KeyProvider
    @ObservationIgnored private let connect: Connect
    @ObservationIgnored private let defaults: UserDefaults
    /// False in the app hosted by tests: a foreground return neither connects nor watches the network.
    @ObservationIgnored private let autoConnects: Bool
    /// The host key each Mac last presented, pinned or not: what "Trust new key" pins after confirmation.
    private(set) var seenHostKeys: [UUID: String] = [:]

    /// A screen to show, applied by `RootView`.
    private(set) var navigationRequest: NavigationRequest?
    /// On the tab in use (a menu's Terminal or Space, a banner's chat): Back returns to where you were.
    func push(_ route: Route) { navigationRequest = NavigationRequest(route: route) }

    init(
        configs: MacConfigStore = MacConfigStore(),
        defaults: UserDefaults = .standard,
        preferences: Preferences? = nil,
        transcriptCache: TranscriptCache = TranscriptCache(storage: DirectoryCacheStorage.caches()),
        autoConnects: Bool = true,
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
        self.defaults = defaults
        self.preferences = preferences ?? Preferences(defaults: defaults)
        self.transcriptCache = transcriptCache
        self.keyProvider = keyProvider
        self.connect = connect
        self.autoConnects = autoConnects
        // Read state lives in Herdr's shared `herdr.seen` label now; drop the old phone-only copy.
        UserDefaults.standard.removeObject(forKey: "herdz.lastSeenTurn")
        onboardingComplete = defaults.bool(forKey: "herdz.onboardingComplete")
        // Setup saves a Mac before Checking passes; one left over (the app was killed mid-setup, or the check
        // failed and the user went away) goes, current or not: setup starts over at Welcome anyway.
        for mac in configs.macs where !mac.verified { configs.remove(id: mac.id) }
    }

    /// Set only by "Open Herdz" on the Checking screen — pinning the host key mid-check must not switch screens.
    private(set) var onboardingComplete: Bool
    var isOnboarded: Bool { onboardingComplete && configs.current?.verified == true && configs.current?.pinnedHostKey != nil }

    func finishOnboarding() {
        onboardingComplete = true
        defaults.set(true, forKey: "herdz.onboardingComplete")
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
                Task { @MainActor in self.noteHostKey(macID: mac.id, seen: seen) }
            }
        }
    }

    func startConnection() {
        guard connection == nil, !changingMac, let mac = configs.current else { return }
        if bannerTask == nil {
            let banners = banners, store = store
            bannerTask = Task { await banners.run(store: store) }
        }
        let c = ConnectionController(store: store, makeOpener: opener(for: mac), mapError: SSHErrorMapping.map)
        connection = c
        c.connect()
    }

    /// "Try again" after a failure, and a stale connection on return: a fresh controller.
    func restartConnection() async {
        await stopConnection()
        startConnection()
    }

    /// Pull to reload. Connected: a fresh terminal listing and layout on the live session (repairs anything an
    /// event misapplied). Otherwise: what the banner's retry does, then waits for it to connect or fail.
    /// Ends after `refreshCap` whatever happens (the wait for a connection stops; a restart under way carries on).
    @ObservationIgnored var refreshCap: Duration = .seconds(10)

    func refresh() async {
        let work = Task { @MainActor in
            switch connection?.state.pullAction {
            case .resync:
                await connection?.resync()
                return
            case .wait:
                break
            case .restart, nil:
                await restartConnection()
            }
            while !Task.isCancelled {
                switch connection?.state {
                case .connected, .failed, nil: return
                default: try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        let cap = refreshCap
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await work.value }
            group.addTask { try? await Task.sleep(for: cap) }
            await group.next()
            group.cancelAll()
            work.cancel()   // `work.value` ignores the group's cancellation, so the group would wait for it
        }
    }

    func stopConnection() async {
        stopsInFlight += 1
        defer { stopsInFlight -= 1 }
        // Detach first so a foreground return during the await can start a fresh connection.
        let old = connection
        connection = nil
        banners.reset(baseline: AgentAlerts.snapshot(store.terminals))
        await old?.disconnect()
    }

    func chatModel(for terminalID: String) -> ChatModel {
        // Another Mac's terminals are not this Mac's: start over when the target changes.
        if chatModelsMacID != configs.currentID {
            chatModels.removeAll()
            recentChats.removeAll()
            // Saved transcripts belong to the previous Mac. (Not on the first call: nothing to forget yet.)
            if chatModelsMacID != nil { let cache = transcriptCache; Task { await cache.clear() } }
            chatModelsMacID = configs.currentID
        }
        for evicted in recentChats.touch(terminalID, pinned: mustKeepChat) { chatModels[evicted] = nil }
        if let m = chatModels[terminalID] {
            // Its `agent` stopped following the store when the chat closed: catch up before the view reads it,
            // so a block that began meanwhile isn't taken as new (haptic, sheet) on reopen.
            m.syncAgent()
            return m
        }
        let m = ChatModel(terminalID: terminalID, store: store, deps: chatDeps())
        m.prompts.readFile = planFileReader()
        chatModels[terminalID] = m
        return m
    }

    func terminalScreenModel(for terminalID: String) -> TerminalScreenModel {
        TerminalScreenModel(terminalID: terminalID, store: store, deps: terminalDeps)
    }

    /// Memory warning: keep only the most recent chat, and any whose state would be lost (`ChatModel.mustKeep`:
    /// on screen, a draft, attachments, pending sends). The others reopen from the transcript cache.
    func trimChatModels() {
        for evicted in recentChats.keep(1, pinned: mustKeepChat) { chatModels[evicted] = nil }
    }

    private func mustKeepChat(_ terminalID: String) -> Bool { chatModels[terminalID]?.mustKeep ?? false }

    /// One per Mac (its folders' commands), bound to that Mac like the deps.
    @ObservationIgnored private var slashCatalogStore: (mac: UUID?, catalog: SlashCatalog)?
    /// The current Mac's catalog, rebuilt at use whenever the Mac differs (switch, forget, onboarding another).
    private var slashCatalog: SlashCatalog {
        let mac = configs.currentID
        if let s = slashCatalogStore, s.mac == mac { return s.catalog }
        let catalog = SlashCatalog(runner: LiveCommandRunner { [weak self] in await self?.requests(for: mac) })
        slashCatalogStore = (mac, catalog)
        return catalog
    }

    /// The live connection's request client, only while `mac` is still the current Mac. hc addresses repeat
    /// across Macs (both have a `t1`), so anything built for one Mac must never reach another.
    func requests(for mac: UUID?) -> HCClient? {
        guard configs.currentID == mac else { return nil }
        return connection?.requests
    }

    func chatDeps() -> ChatDeps {
        // Read the connection when each call runs: a model made before connecting (or across a restart) stays live.
        // Bound to the Mac current now: after a switch every call throws `.offline`.
        let mac = configs.currentID
        let client: @Sendable () async -> HCClient? = { [weak self] in await self?.requests(for: mac) }
        // One chat's process starts: a re-locate (every 10 s while working) reads `ps` only for a new pid.
        let starts = ProcessStartCache()
        return ChatDeps(
            locate: { [weak self] pid in
                // No link is "not connected", not "no session": the chat must not say the conversation is missing.
                guard let self, let client = await requests(for: mac), let dirs = await connection?.configDirs else { throw ActionError.offline }
                let start: SessionLocator.ProcessStart = { pid in
                    try await starts.start(pid) { try await SessionLocator.processStart(client: client, pid: $0) }
                }
                if let ref = try await dirs.locate(pid: pid, files: HCFileReader(client: client), processStart: start) { return ref }
                // Nothing matched a cached start: the pid may be a new process's. Ask `ps` again.
                guard starts.forget(pid) else { return nil }
                return try await dirs.locate(pid: pid, files: HCFileReader(client: client), processStart: start)
            },
            source: LiveTranscriptSource(client: client),
            send: { t, text in try await AgentActions(client: Self.require(client)).reply(terminal: t, text: text) },
            stop: { t in try await AgentActions(client: Self.require(client)).stop(terminal: t) },
            approve: { t, d, expected, pending in
                try await AgentActions(client: Self.require(client)).approve(terminal: t, decision: d, expected: expected, currentPending: pending)
            },
            answer: { t, run, pending in
                try await AgentActions(client: Self.require(client)).answer(terminal: t, run: run, currentPending: pending)
            },
            markSeen: { t in try await TerminalActions(client: Self.require(client)).markSeen(t) },
            cache: transcriptCache,
            files: FilePreviewDeps(source: LiveTranscriptSource(client: client), runner: LiveCommandRunner(client: client)),
            runner: LiveCommandRunner(client: client),
            screen: { terminal in try await TerminalFooter.read(terminal: terminal, client: Self.require(client)) },
            composer: ComposerDeps(
                keys: { t, k in try await TerminalActions(client: Self.require(client)).keys(t, names: k) },
                put: { t, name, data in try await TerminalActions(client: Self.require(client)).put(t, name: name, data: data) },
                catalog: slashCatalog,
                status: { t in try await TerminalActions(client: Self.require(client)).status(t) }
            )
        )
    }

    /// Reads a text file whole, for the plan card (the plan file, not the call's possibly stale `input.plan`).
    private func planFileReader() -> @Sendable (String) async throws -> String {
        let mac = configs.currentID
        let source = LiveTranscriptSource(client: { [weak self] in await self?.requests(for: mac) })
        return { path in try await source.read(path: path, offset: 1, limit: nil).text }
    }

    private static func require(_ client: @Sendable () async -> HCClient?) async throws -> HCClient {
        guard let c = await client() else { throw ActionError.offline }
        return c
    }

    /// Previews and tests replace the live deps.
    @ObservationIgnored var terminalDepsOverride: TerminalDeps?

    var terminalDeps: TerminalDeps { terminalDepsOverride ?? liveTerminalDeps() }

    /// Reads the connection when each call runs, like `chatDeps()`, and is bound to the Mac current now the same
    /// way. Placement follows the plan 3 spike.
    func liveTerminalDeps() -> TerminalDeps {
        let mac = configs.currentID
        let client: @Sendable () async -> HCClient? = { [weak self] in await self?.requests(for: mac) }
        @Sendable func terminal() async throws -> TerminalActions { TerminalActions(client: try await Self.require(client)) }
        @Sendable func layout() async throws -> LayoutActions { LayoutActions(client: try await Self.require(client)) }
        return TerminalDeps(
            screen: { t, history in try await terminal().screen(t, history: history) },
            send: { t, text in try await terminal().send(t, text: text) },
            keys: { t, keys in try await terminal().keys(t, names: keys) },
            status: { t in try await terminal().status(t) },
            interrupt: { t in try await terminal().interrupt(t) },
            close: { t in try await terminal().close(t) },
            restart: { t in
                do { _ = try await layout().restart(t, recipe: LayoutCapabilities.newTerminal) }
                catch let error as RestartError { throw error.surfaced }
            },
            newTerminal: { request in
                _ = try await layout().newTerminal(request, recipe: LayoutCapabilities.newTerminal)
            },
            newTab: { space, folder in
                try await layout().createTab(spaceID: space, folder: folder, recipe: LayoutCapabilities.newTab)
            },
            newSpace: { folder in
                try await layout().createSpace(folder: folder, recipe: LayoutCapabilities.newSpace)
            }
        )
    }

    /// Onboarding: the saved config for this target, or a new unverified one (added and made current). Never
    /// duplicates per target. An earlier attempt at another address (unverified) goes: one Mac per setup.
    func macConfig(for target: SSHTarget) -> MacConfig {
        dropUnverified(except: target, keepingCurrent: false)
        if let existing = configs.macs.first(where: { $0.target == target }) {
            if configs.current?.id != existing.id { configs.select(existing.id) }
            return existing
        }
        let mac = MacConfig(id: UUID(), name: target.host, target: target, pinnedHostKey: nil, verified: false)
        configs.add(mac)
        return mac
    }

    /// Settings › Add Mac and Edit: the saved config for `target`, or a new unverified one, **without** making it
    /// current. `pinning`: the host key to expect (Edit keeps the Mac's key when only the user or port changes).
    /// `created`: this call saved it (the sheet discards it again on Cancel). Another unverified attempt goes.
    func draftMac(for target: SSHTarget, pinning: String? = nil) -> (mac: MacConfig, created: Bool) {
        dropUnverified(except: target, keepingCurrent: true)
        if let existing = configs.macs.first(where: { $0.target == target }) { return (existing, false) }
        let mac = MacConfig(id: UUID(), name: target.host, target: target, pinnedHostKey: pinning, verified: false)
        configs.add(mac, makeCurrent: false)
        return (mac, true)
    }

    /// Unverified Macs at other addresses: earlier attempts in this setup.
    private func dropUnverified(except target: SSHTarget, keepingCurrent: Bool) {
        for mac in configs.macs where !mac.verified && mac.target != target {
            if keepingCurrent, mac.id == configs.currentID { continue }
            removeSaved(mac.id)
        }
    }

    /// Checking passed for this Mac: from now on it can be used.
    func markVerified(_ id: UUID) { configs.markVerified(id: id) }

    /// Edit: `draftID` (the new address, checked) replaces `id`'s address and host key. The Mac keeps its place
    /// and, if it was named after its address, takes the new one. The current Mac starts over on the new address.
    func applyEdit(of id: UUID, from draftID: UUID) async {
        guard let old = configs.macs.first(where: { $0.id == id }),
              let draft = configs.macs.first(where: { $0.id == draftID }), draft.verified else { return }
        if id == draftID {
            if id == configs.currentID { await restartConnection() }
            return
        }
        var mac = old
        mac.target = draft.target
        mac.pinnedHostKey = draft.pinnedHostKey
        if old.name == old.target.host { mac.name = draft.target.host }
        removeSaved(draftID)
        seenHostKeys[id] = nil
        guard id == configs.currentID else { configs.update(mac); return }
        // Possibly another Mac now: what was open belongs to the old address.
        await changeMac { configs.update(mac) }
        startConnection()
    }

    /// A saved Mac other than `id` at `target`: an edit can't make two of the same.
    func otherMac(at target: SSHTarget, than id: UUID) -> MacConfig? {
        configs.macs.first { $0.target == target && $0.id != id && $0.verified }
    }

    /// Removes a Mac that Add Mac saved but never finished. Never the current one.
    func discardDraftMac(_ id: UUID) {
        guard id != configs.currentID else { return }
        removeSaved(id)
    }

    /// Add Mac closing: the Macs it saved go, except `keeping` (one whose checks passed: saved, not current).
    func discardDrafts(_ ids: Set<UUID>, keeping: UUID?) {
        for id in ids where id != keeping { discardDraftMac(id) }
    }

    /// Makes a saved, trusted Mac current: the old Mac's terminals, chats and saved transcripts go, then it connects.
    func switchMac(to id: UUID) async {
        guard id != configs.currentID, !changingMac, let mac = configs.macs.first(where: { $0.id == id }),
              mac.verified, mac.pinnedHostKey != nil else { return }
        await changeMac { configs.select(id) }
        startConnection()
    }

    /// Stops the connection, applies `change` to the saved Macs, then clears what was the old Mac's. No connection
    /// starts meanwhile (a foreground return or a path change during the stop): the caller starts the new one.
    private func changeMac(_ change: () -> Void) async {
        changingMac = true
        defer { changingMac = false }
        await stopConnection()
        change()
        await clearMacState()
    }

    /// Forgets a saved Mac. The current one goes through `forgetCurrentMac` (another takes over, or onboarding).
    func forgetMac(_ id: UUID) async {
        if id == configs.currentID { await forgetCurrentMac(); return }
        removeSaved(id)
    }

    /// A Mac that isn't current: its config and the host key it last presented.
    private func removeSaved(_ id: UUID) {
        configs.remove(id: id)
        seenHostKeys[id] = nil
    }

    /// What belonged to the Mac that was current: its terminals and layout, chats, saved transcripts and banners.
    /// Banners start over with no baseline: the next Mac's first snapshot is not diffed against this one's.
    private func clearMacState() async {
        store.applySnapshot(seq: 0, terminals: [])
        store.setLayout(.empty)
        chatModels.removeAll()
        recentChats.removeAll()
        chatModelsMacID = nil
        lastPathRestart = nil
        lastPath = nil
        cancelPendingPathCheck()
        banners.reset()
        banners.clearOnScreen()
        macGeneration += 1
        await transcriptCache.clear()
    }

    /// The key pinned for `target`'s Mac; nil for a Mac not saved yet. Never another Mac's (the current one may be).
    func pinnedHostKey(for target: SSHTarget) -> String? {
        configs.macs.first { $0.target == target }?.pinnedHostKey
    }

    /// Trust on first use: records the key only if none is pinned yet.
    func pinHostKeyIfNeeded(macID: UUID, seen: String) {
        guard var m = configs.macs.first(where: { $0.id == macID }), m.pinnedHostKey == nil else { return }
        m.pinnedHostKey = seen
        configs.update(m)
    }

    /// Every host key a Mac presents: remembered for "Trust new key", and pinned if none is pinned yet.
    func noteHostKey(macID: UUID, seen: String) {
        seenHostKeys[macID] = seen
        pinHostKeyIfNeeded(macID: macID, seen: seen)
    }

    /// The current Mac's newly presented key, if its fingerprint is `fingerprint` (the one on screen).
    func newHostKey(matching fingerprint: String) -> String? {
        guard let id = configs.currentID else { return nil }
        return HostKeyRepin.key(seen: seenHostKeys[id], confirmedFingerprint: fingerprint)
    }

    /// After the user confirmed `fingerprint`: pin the key that has it and reconnect. False (nothing changes)
    /// when the Mac last presented a different key.
    @discardableResult
    func trustNewHostKey(fingerprint: String) async -> Bool {
        guard let id = configs.currentID, let key = newHostKey(matching: fingerprint) else { return false }
        configs.repin(id: id, key: key)
        await restartConnection()
        return true
    }

    /// Removes the current Mac. Its saved chats go too; the phone's key stays. With another Mac saved, that
    /// one becomes current and connects; with none left, back to onboarding.
    func forgetCurrentMac() async {
        guard let id = configs.currentID, !changingMac else { return }
        await changeMac {
            configs.remove(id: id)
            seenHostKeys[id] = nil
        }
        // Only a verified Mac takes over; half-added ones go with it rather than reopen setup on them.
        if configs.current?.verified == true, configs.current?.pinnedHostKey != nil { await restartConnection(); return }
        for mac in configs.macs { removeSaved(mac.id) }
        onboardingComplete = false
        defaults.set(false, forKey: "herdz.onboardingComplete")
    }

    /// While in the foreground: a Wi-Fi to cellular switch (or a return from no network) reconnects at once.
    func startWatchingNetwork(_ paths: () -> AsyncStream<NetworkPath> = NetworkWatcher.paths) {
        guard pathTask == nil else { return }
        let stream = paths()
        pathTask = Task { [weak self] in for await path in stream { self?.pathChanged(path) } }
    }

    /// `lastPath` stays, so a brief background while the network changes is compared with the path before it.
    func stopWatchingNetwork() {
        pathTask?.cancel(); pathTask = nil
        settleTask?.cancel(); settleTask = nil
        cancelPendingPathCheck()
    }

    private func cancelPendingPathCheck() {
        pendingPathCheck?.cancel(); pendingPathCheck = nil
        pendingBaseline = nil
    }

    /// Acts once the path has held for `pathSettleDelay`; a newer path restarts the wait.
    func pathChanged(_ path: NetworkPath) {
        settleTask?.cancel()
        let delay = pathSettleDelay
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.pathSettled(path, now: .now)
        }
    }

    /// Only the current connection is ever replaced; with none (switched away, forgotten, stopped) a path
    /// change just records the path. A change inside `pathMinimumGap` of the last restart is deferred to the
    /// end of the gap, then judged against the path from before it.
    func pathSettled(_ path: NetworkPath, now: ContinuousClock.Instant) async {
        let previous = lastPath
        lastPath = path
        pendingPathCheck?.cancel(); pendingPathCheck = nil
        let baseline = pendingBaseline ?? previous
        pendingBaseline = nil
        guard isOnboarded, pathTask != nil else { return }
        // Watching and onboarded with a trusted Mac but no connection, and no stop under way: bring it back.
        if connection == nil {
            if stopsInFlight == 0, configs.current?.pinnedHostKey != nil { startConnection() }
            return
        }
        guard PathReconnect.shouldReconnect(from: baseline, to: path, state: connection?.state, sinceLast: nil) else { return }
        if let last = lastPathRestart, now - last < pathMinimumGap {
            pendingBaseline = baseline
            let wait = pathMinimumGap - (now - last)
            pendingPathCheck = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, let self else { return }
                pendingPathCheck = nil      // this task is running; don't let pathSettled cancel it
                await pathSettled(path, now: .now)
            }
            return
        }
        await restartForPath(now: now)
    }

    /// A restart that checks, after the stop, that nothing moved on meanwhile: backgrounded, forgotten, switched.
    private func restartForPath(now: ContinuousClock.Instant) async {
        let mac = configs.currentID
        lastPathRestart = now
        await stopConnection()
        // Not `Task.isCancelled`: a newer path cancels the settle that runs this, and the connection must still come back.
        guard pathTask != nil, isOnboarded, configs.currentID == mac, connection == nil else { return }
        startConnection()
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
            guard autoConnects else { return }
            startWatchingNetwork()
            guard isOnboarded else { return }
            if Self.shouldRestart(backgroundedAt: away, now: .now, state: connection?.state) {
                Task { await restartConnection() }
            } else {
                startConnection()
            }
        case .background:
            stopWatchingNetwork()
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
