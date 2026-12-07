import Foundation
import Observation
import Synchronization

public enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case failed(ConnectionError)
}

@MainActor
@Observable
public final class ConnectionController {
    public struct Timing: Sendable {
        public var heartbeatTimeout: Duration
        public var backoff: [Duration]
        public init(heartbeatTimeout: Duration, backoff: [Duration]) {
            precondition(!backoff.isEmpty, "backoff needs at least one step")
            self.heartbeatTimeout = heartbeatTimeout
            self.backoff = backoff
        }
        public static let standard = Timing(heartbeatTimeout: .seconds(40), backoff: [1, 2, 5, 10, 30].map { .seconds($0) })
    }

    public private(set) var state: ConnectionState = .idle
    public private(set) var requests: HCClient?
    public private(set) var hcVersion: String?
    public private(set) var configDirs: [String] = []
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

    /// True while run `gen` is the live one and its task is not cancelled. Checked before every
    /// publish of state, requests, or store changes, so a superseded run can't leak into a newer one.
    private func isCurrent(_ gen: Int) -> Bool { gen == generation && !Task.isCancelled }

    private func run(_ gen: Int) async {
        var attempt = 0
        while isCurrent(gen) {
            state = attempt == 0 ? .connecting : .reconnecting(attempt: attempt)
            do {
                try await runSession(gen: gen) { attempt = 0 }
            } catch {
                let mapped = mapError(error)
                if mapped.isFatal {
                    guard isCurrent(gen) else { return }
                    state = .failed(mapped)
                    runTask = nil
                    return
                }
            }
            guard isCurrent(gen) else { break }
            attempt += 1
            // Leave .connected as soon as the session drops, not after the backoff.
            state = .reconnecting(attempt: attempt)
            let delay = timing.backoff[min(attempt - 1, timing.backoff.count - 1)]
            try? await Task.sleep(for: delay)
        }
    }

    /// One SSH session: three hc channels (requests, events, doc). Returns when it drops.
    /// Every client opened is closed, and the opener shut down, before this returns.
    private func runSession(gen: Int, onConnected: () -> Void) async throws {
        let opener = try await makeOpener()
        let clients = SessionClients()
        do {
            try await runSession(gen: gen, opener: opener, clients: clients, onConnected: onConnected)
        } catch {
            await endSession(opener: opener, clients: clients)
            throw error
        }
        await endSession(opener: opener, clients: clients)
    }

    private func endSession(opener: any HCChannelOpener, clients: SessionClients) async {
        // Only clear `requests` if it is still this session's client, not a newer session's.
        if let current = requests, clients.all.contains(where: { $0 === current }) { requests = nil }
        await clients.closeAll()
        await opener.shutdown()
    }

    private func runSession(
        gen: Int,
        opener: any HCChannelOpener,
        clients: SessionClients,
        onConnected: () -> Void
    ) async throws {
        let setup = try await Self.setUp(within: timing.heartbeatTimeout, opener: opener, clients: clients)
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
                    if n.method == "event" { try? await self.refreshLayout(req, gen: gen) }
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    try? await Task.sleep(for: timeout / 4)
                    if await beat.elapsed > timeout { return }
                }
            }
            await group.next()
            group.cancelAll()
            // Fail any call still in flight (e.g. a layout refresh on a half-open link) right away,
            // so the remaining children finish and the group can return.
            await clients.closeAll()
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
        let configDirs: [String]
    }

    /// hello → open events/docs → subscribe both → doc.get → config dirs, all within `limit`.
    /// On timeout the session's clients are closed and a non-fatal error is thrown.
    private nonisolated static func setUp(
        within limit: Duration,
        opener: any HCChannelOpener,
        clients: SessionClients
    ) async throws -> SessionSetup {
        try await withThrowingTaskGroup(of: SessionSetup.self) { group in
            group.addTask { try await setUp(opener: opener, clients: clients) }
            group.addTask {
                try await Task.sleep(for: limit)
                await clients.closeAll()
                throw ConnectionError.other("Mac didn't answer in time.")
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private nonisolated static func setUp(opener: any HCChannelOpener, clients: SessionClients) async throws -> SessionSetup {
        let req = try await clients.open(opener)
        let hello = try await req.call("hello", as: HelloResult.self)
        guard HCVersion.isSupported(hello.version) else { throw ConnectionError.hcTooOld(hello.version) }

        let events = try await clients.open(opener)
        let docs = try await clients.open(opener)

        let snapshot = try await events.call("events.subscribe")
        _ = try await docs.call("events.subscribe", ["docs": .array([.string("herdr-app")])])
        let layout = try await fetchLayout(req)
        let dirs = (try? await SessionLocator.discoverConfigDirs(client: req)) ?? []
        try Task.checkCancellation()   // the `try?` above swallows a cancellation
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

/// The clients opened for one session, so they can all be closed whichever way it ends.
final class SessionClients: Sendable {
    private let list = Mutex<[HCClient]>([])

    func open(_ opener: any HCChannelOpener) async throws -> HCClient {
        let client = HCClient(channel: try await opener.openChannel())
        list.withLock { $0.append(client) }
        await client.start()
        return client
    }

    var all: [HCClient] { list.withLock { $0 } }

    func closeAll() async {
        for client in all { await client.close() }
    }
}

actor Heartbeat {
    private var last = ContinuousClock.now
    func touch() { last = .now }
    var elapsed: Duration { ContinuousClock.now - last }
}
