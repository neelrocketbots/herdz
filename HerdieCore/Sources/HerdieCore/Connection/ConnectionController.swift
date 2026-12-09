import Foundation
import Observation
import Synchronization

public enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    /// `lastError` is why the last attempt failed (nil after a dropped session), shown in the Reconnecting bar.
    case reconnecting(attempt: Int, lastError: ConnectionError?)
    case failed(ConnectionError)

    /// The error to show: the fatal one, or the last retryable one while reconnecting.
    public var lastError: ConnectionError? {
        switch self {
        case .reconnecting(_, let error): error
        case .failed(let error): error
        case .idle, .connecting, .connected: nil
        }
    }
}

extension ConnectionState {
    public enum PullAction: Equatable, Sendable { case resync, restart, wait }

    /// What a pull to reload does: resync while connected; wait while a first connection is being set up
    /// (restarting would tear it down); otherwise do what the banner's retry does.
    public var pullAction: PullAction {
        switch self {
        case .connected: .resync
        case .idle, .connecting: .wait
        case .reconnecting, .failed: .restart
        }
    }
}

@MainActor
@Observable
public final class ConnectionController {
    public struct Timing: Sendable {
        public var heartbeatTimeout: Duration
        public var backoff: [Duration]
        /// How long a session teardown waits for its channels to close. On a dead link a close
        /// can hang, so the controller moves on after this and leaves the closes running.
        public var closeGrace: Duration
        public init(heartbeatTimeout: Duration, backoff: [Duration], closeGrace: Duration = .seconds(2)) {
            precondition(!backoff.isEmpty, "backoff needs at least one step")
            self.heartbeatTimeout = heartbeatTimeout
            self.backoff = backoff
            self.closeGrace = closeGrace
        }
        public static let standard = Timing(heartbeatTimeout: .seconds(40), backoff: [1, 2, 5, 10, 30].map { .seconds($0) })
    }

    public private(set) var state: ConnectionState = .idle
    public private(set) var requests: HCClient?
    public private(set) var hcVersion: String?
    /// The session's Claude config dirs; nil while not connected.
    public private(set) var configDirs: ConfigDirectories?
    public let store: HerdrStore

    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let makeOpener: @Sendable () async throws -> any HCChannelOpener
    @ObservationIgnored private let mapError: @Sendable (Error) -> ConnectionError
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Bumped by connect() and disconnect(); a run only publishes while its generation is current.
    @ObservationIgnored private var generation = 0

    public init(
        store: HerdrStore,
        timing: Timing = .standard,
        makeOpener: @escaping @Sendable () async throws -> any HCChannelOpener,
        mapError: @escaping @Sendable (Error) -> ConnectionError
    ) {
        self.store = store
        self.timing = timing
        self.makeOpener = makeOpener
        self.mapError = mapError
    }

    public func connect() {
        guard runTask == nil else { return }
        generation += 1
        let gen = generation
        runTask = Task { await self.run(gen) }
    }

    /// Stops the run loop and returns once it has fully stopped. Sets `.idle` unless a newer
    /// `connect()` started while this was waiting.
    public func disconnect() async {
        let task = runTask
        runTask = nil
        generation += 1
        let gen = generation
        task?.cancel()
        await task?.value
        if generation == gen { state = .idle }
    }

    /// Pull to reload: a fresh terminal listing and layout from the live session, applied to the store.
    /// The event streams keep running. `terminal.list` carries no seq, so a listing is applied only if no
    /// event landed while it was in flight (it may predate that event, and would resurrect a removed
    /// terminal or revert a status). A raced listing is fetched again, a few times; if every attempt
    /// raced, it is not applied and the live stream stays authoritative (returns false).
    /// The layout is independent of the seq and is applied whenever it was fetched.
    /// Returns false when there is no live session, a call failed, or no listing was applied.
    @discardableResult
    public func resync() async -> Bool {
        guard state == .connected, let req = requests else { return false }
        let gen = generation
        for _ in 0..<Self.resyncAttempts {
            let before = store.seq
            do {
                let list = try await req.call("terminal.list", ["all": .bool(true)])
                let layout = try await Self.fetchLayout(req)
                guard isCurrent(gen), requests === req else { return false }
                store.setLayout(layout)
                if store.seq != before { continue }
                store.applyListing(terminals: list["terminals"]?.arrayValue ?? [])
                return true
            } catch {
                return false
            }
        }
        return false
    }

    private nonisolated static let resyncAttempts = 3

    /// True while run `gen` is the live one and its task is not cancelled. Checked before every
    /// publish of state, requests, or store changes, so a superseded run can't leak into a newer one.
    private func isCurrent(_ gen: Int) -> Bool { gen == generation && !Task.isCancelled }

    private func run(_ gen: Int) async {
        var attempt = 0
        var lastError: ConnectionError?
        while isCurrent(gen) {
            state = attempt == 0 ? .connecting : .reconnecting(attempt: attempt, lastError: lastError)
            do {
                try await runSession(
                    gen: gen,
                    onConnected: { attempt = 0; lastError = nil },
                    // Leave .connected as soon as the session drops, before its teardown.
                    onDropped: { self.state = .reconnecting(attempt: attempt + 1, lastError: nil) }
                )
            } catch {
                let mapped = mapError(error)
                if mapped.isFatal {
                    guard isCurrent(gen) else { return }
                    state = .failed(mapped)
                    runTask = nil
                    return
                }
                lastError = mapped
            }
            guard isCurrent(gen) else { break }
            attempt += 1
            state = .reconnecting(attempt: attempt, lastError: lastError)
            let delay = timing.backoff[min(attempt - 1, timing.backoff.count - 1)]
            try? await Task.sleep(for: delay)
        }
    }

    /// One SSH session: three hc channels (requests, events, doc). Returns when it drops.
    /// The opener is always shut down, and every client closed (waiting at most `closeGrace`), before this returns.
    private func runSession(gen: Int, onConnected: () -> Void, onDropped: () -> Void) async throws {
        let clients = SessionClients(opener: try await makeOpener())
        do {
            try await runSession(gen: gen, clients: clients, onConnected: onConnected, onDropped: onDropped)
        } catch {
            await endSession(clients)
            throw error
        }
        await endSession(clients)
    }

    private func endSession(_ clients: SessionClients) async {
        clearRequests(of: clients)
        // Not cancelled with the run task, so a disconnect() still gets the bounded wait for closes.
        let grace = timing.closeGrace
        await Task { await clients.tearDown(grace: grace) }.value
    }

    /// Only clears `requests` if it is still this session's client, not a newer session's.
    private func clearRequests(of clients: SessionClients) {
        if let current = requests, clients.all.contains(where: { $0 === current }) { requests = nil }
    }

    private func runSession(
        gen: Int,
        clients: SessionClients,
        onConnected: () -> Void,
        onDropped: () -> Void
    ) async throws {
        let setup = try await Self.setUp(within: timing.heartbeatTimeout, grace: timing.closeGrace, clients: clients)
        guard isCurrent(gen) else { throw CancellationError() }

        store.applySnapshot(seq: setup.seq, terminals: setup.terminals)
        store.setLayout(setup.layout)
        configDirs = setup.configDirs
        requests = setup.req
        hcVersion = setup.version
        state = .connected
        onConnected()

        let (req, events, docs) = (setup.req, setup.events, setup.docs)
        let beat = Heartbeat()
        let timeout = timing.heartbeatTimeout
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await n in events.notifications {
                    await beat.touch()
                    guard await self.handle(n, gen: gen) else { return }
                }
            }
            group.addTask {
                for await n in docs.notifications {
                    await beat.touch()
                    if n.method == "event" || n.method == "missed" { try? await self.refreshLayout(req, gen: gen) }
                }
            }
            group.addTask {
                // The requests channel carries no notifications; its stream ends when the channel dies.
                for await _ in req.notifications {}
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(for: timeout / 4)
                    if await beat.elapsed > timeout { return }
                }
            }
            await group.next()
            // Cancelling fails any call still in flight (e.g. a layout refresh on a half-open link),
            // so the remaining children finish and the group returns.
            group.cancelAll()
            if isCurrent(gen) {
                clearRequests(of: clients)
                onDropped()
            }
        }
    }

    /// Returns false when the session must be rebuilt (a `missed` without a snapshot).
    private func handle(_ n: RPCNotification, gen: Int) -> Bool {
        guard isCurrent(gen) else { return false }
        switch n.method {
        case "event":
            if let event = HerdrEvent(params: n.params) { store.apply(event) }
            return true
        case "missed":
            if let terminals = n.params["terminals"]?.arrayValue, let seq = n.params["seq"]?.int64Value {
                store.applySnapshot(seq: UInt64(seq), terminals: terminals)
                return true
            }
            return false
        default:
            return true
        }
    }

    private func refreshLayout(_ req: HCClient, gen: Int) async throws {
        let layout = try await Self.fetchLayout(req)
        guard isCurrent(gen) else { return }
        store.setLayout(layout)
    }

    // MARK: - Session setup (off the main actor, bounded by a timeout)

    private struct SessionSetup: Sendable {
        let req: HCClient
        let events: HCClient
        let docs: HCClient
        let version: String
        let seq: UInt64
        let terminals: [JSONValue]
        let layout: HerdrLayout
        let configDirs: ConfigDirectories
    }

    /// hello → open events/docs → subscribe both → doc.get → config dirs, all within `limit`.
    /// On timeout the session is torn down (opener shut down, clients closed) and a non-fatal error is thrown.
    private nonisolated static func setUp(
        within limit: Duration,
        grace: Duration,
        clients: SessionClients
    ) async throws -> SessionSetup {
        let timedOut = Flag()
        return try await withThrowingTaskGroup(of: SessionSetup.self) { group in
            group.addTask { try await setUp(clients: clients) }
            group.addTask {
                try await Task.sleep(for: limit)
                timedOut.set()
                await clients.tearDown(grace: grace)
                throw ConnectionError.other("Mac didn't answer in time.")
            }
            defer { group.cancelAll() }
            do {
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            } catch where timedOut.isSet {
                // The teardown fails the stalled call, which can win the race to throw first.
                throw ConnectionError.other("Mac didn't answer in time.")
            }
        }
    }

    private nonisolated static func setUp(clients: SessionClients) async throws -> SessionSetup {
        let req = try await clients.open()
        let hello = try await req.call("hello", as: HelloResult.self)
        guard HCVersion.isSupported(hello.version) else { throw ConnectionError.hcTooOld(hello.version) }

        let events = try await clients.open()
        let docs = try await clients.open()

        let snapshot = try await events.call("events.subscribe")
        _ = try await docs.call("events.subscribe", ["docs": .array([.string("herdr-app")])])
        let layout = try await fetchLayout(req)
        // A failed discovery is unknown, not none: the chat asks again when it needs them.
        let found = try? await SessionLocator.discoverConfigDirs(client: req)
        try Task.checkCancellation()   // the `try?` above swallows a cancellation
        let dirs = ConfigDirectories(known: found, attemptedAt: .now) { try await SessionLocator.discoverConfigDirs(client: req) }
        return SessionSetup(
            req: req, events: events, docs: docs,
            version: hello.version,
            seq: UInt64(snapshot["seq"]?.int64Value ?? 0),
            terminals: snapshot["terminals"]?.arrayValue ?? [],
            layout: layout,
            configDirs: dirs
        )
    }

    private nonisolated static func fetchLayout(_ req: HCClient) async throws -> HerdrLayout {
        let doc = try await req.call("doc.get", ["name": .string("herdr-app")])
        return try HerdrLayout(doc: doc["value"] ?? .null)
    }
}

/// One session's opener and the clients opened on it, so they can all be torn down whichever way it ends.
final class SessionClients: Sendable {
    let opener: any HCChannelOpener
    private struct State {
        var clients: [HCClient] = []
        var tornDown = false
    }
    private let state = Mutex(State())

    init(opener: any HCChannelOpener) { self.opener = opener }

    func open() async throws -> HCClient {
        let client = HCClient(channel: try await opener.openChannel())
        let accepted = state.withLock { s in
            guard !s.tornDown else { return false }
            s.clients.append(client)
            return true
        }
        guard accepted else {
            // Opened after teardown began: nothing else will close it.
            Task { await client.close() }
            throw HCError.closed(detail: "session ended")
        }
        await client.start()
        return client
    }

    var all: [HCClient] { state.withLock { $0.clients } }

    /// Shuts the opener down (first call only) while closing every client, concurrently.
    /// Shutting the opener down drops the transport, which is what unblocks channel closes on
    /// a dead link. Waits at most `grace` for the clients; any close still running carries on.
    func tearDown(grace: Duration) async {
        let (clients, first) = state.withLock { s in
            defer { s.tornDown = true }
            return (s.clients, !s.tornDown)
        }
        await withTaskGroup(of: Void.self) { group in
            if first { group.addTask { await self.opener.shutdown() } }
            group.addTask { await Self.close(clients, within: grace) }
        }
    }

    private static func close(_ clients: [HCClient], within grace: Duration) async {
        let (done, finished) = AsyncStream<Void>.makeStream()
        Task {
            await withTaskGroup(of: Void.self) { group in
                for client in clients { group.addTask { await client.close() } }
            }
            finished.finish()
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in done {} }
            group.addTask { try? await Task.sleep(for: grace) }
            await group.next()
            group.cancelAll()
        }
    }
}

final class Flag: Sendable {
    private let value = Mutex(false)
    func set() { value.withLock { $0 = true } }
    var isSet: Bool { value.withLock { $0 } }
}

actor Heartbeat {
    private var last = ContinuousClock.now
    func touch() { last = .now }
    var elapsed: Duration { ContinuousClock.now - last }
}
