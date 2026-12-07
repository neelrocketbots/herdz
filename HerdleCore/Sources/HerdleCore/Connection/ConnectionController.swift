import Foundation
import Observation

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
        runTask = Task { await self.run() }
    }

    public func disconnect() async {
        let task = runTask
        runTask = nil
        task?.cancel()
        await task?.value
        state = .idle
    }

    private func run() async {
        var attempt = 0
        while !Task.isCancelled {
            state = attempt == 0 ? .connecting : .reconnecting(attempt: attempt)
            do {
                try await runSession { attempt = 0 }
            } catch {
                let mapped = mapError(error)
                if mapped.isFatal {
                    // A disconnect() in flight owns the state and runTask; don't clobber them.
                    if Task.isCancelled { return }
                    state = .failed(mapped)
                    runTask = nil
                    return
                }
            }
            if Task.isCancelled { break }
            attempt += 1
            // Leave .connected as soon as the session drops, not after the backoff.
            state = .reconnecting(attempt: attempt)
            let delay = timing.backoff.isEmpty ? .zero : timing.backoff[min(attempt - 1, timing.backoff.count - 1)]
            try? await Task.sleep(for: delay)
        }
    }

    /// One SSH session: three hc channels (requests, events, doc). Returns when it drops.
    /// Every client opened is closed, and the opener shut down, before this returns.
    private func runSession(onConnected: () -> Void) async throws {
        let opener = try await makeOpener()
        var clients: [HCClient] = []
        do {
            try await runSession(opener: opener, clients: &clients, onConnected: onConnected)
        } catch {
            await endSession(opener: opener, clients: clients)
            throw error
        }
        await endSession(opener: opener, clients: clients)
    }

    private func endSession(opener: any HCChannelOpener, clients: [HCClient]) async {
        requests = nil
        for c in clients { await c.close() }
        await opener.shutdown()
    }

    private func runSession(
        opener: any HCChannelOpener,
        clients: inout [HCClient],
        onConnected: () -> Void
    ) async throws {
        let req = HCClient(channel: try await opener.openChannel())
        clients.append(req)
        await req.start()
        let hello = try await req.call("hello", as: HelloResult.self)
        guard HCVersion.isSupported(hello.version) else { throw ConnectionError.hcTooOld(hello.version) }

        let events = HCClient(channel: try await opener.openChannel())
        clients.append(events)
        await events.start()
        let docs = HCClient(channel: try await opener.openChannel())
        clients.append(docs)
        await docs.start()

        let snapshot = try await events.call("events.subscribe")
        store.applySnapshot(
            seq: UInt64(snapshot["seq"]?.int64Value ?? 0),
            terminals: snapshot["terminals"]?.arrayValue ?? []
        )
        _ = try await docs.call("events.subscribe", ["docs": .array([.string("herdr-app")])])
        try await refreshLayout(req)
        configDirs = (try? await SessionLocator.discoverConfigDirs(client: req)) ?? []

        requests = req
        hcVersion = hello.version
        state = .connected
        onConnected()

        let beat = Heartbeat()
        let timeout = timing.heartbeatTimeout
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await n in events.notifications {
                    await beat.touch()
                    guard await self.handle(n) else { return }
                }
            }
            group.addTask {
                for await n in docs.notifications {
                    await beat.touch()
                    if n.method == "event" { try? await self.refreshLayout(req) }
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
        }
    }

    /// Returns false when the session must be rebuilt (a `missed` without a snapshot).
    private func handle(_ n: RPCNotification) -> Bool {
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

    private func refreshLayout(_ req: HCClient) async throws {
        let doc = try await req.call("doc.get", ["name": .string("herdr-app")])
        store.setLayout(try HerdrLayout(doc: doc["value"] ?? .null))
    }
}

actor Heartbeat {
    private var last = ContinuousClock.now
    func touch() { last = .now }
    var elapsed: Duration { ContinuousClock.now - last }
}
