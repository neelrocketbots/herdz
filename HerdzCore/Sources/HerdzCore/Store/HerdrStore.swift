import Foundation
import Observation

public struct AgentGroups: Equatable, Sendable {
    public var needsYou: [Terminal]
    public var working: [Terminal]
    public var done: [Terminal]
    public var idle: [Terminal]

    public init(needsYou: [Terminal], working: [Terminal], done: [Terminal], idle: [Terminal]) {
        self.needsYou = needsYou; self.working = working; self.done = done; self.idle = idle
    }
}

@MainActor
@Observable
public final class HerdrStore {
    public private(set) var terminals: [Terminal] = []
    public private(set) var layout: HerdrLayout = .empty
    public private(set) var seq: UInt64 = 0

    @ObservationIgnored private var raw: [String: JSONValue] = [:]
    @ObservationIgnored private var decoded: [String: Terminal] = [:]
    @ObservationIgnored private var order: [String] = []

    public init() {}

    public func applySnapshot(seq: UInt64, terminals: [JSONValue]) {
        raw = [:]
        decoded = [:]
        order = []
        for t in terminals {
            guard let address = t["address"]?.stringValue else { continue }
            raw[address] = t
            order.append(address)
        }
        self.seq = seq
        rebuild()
    }

    /// Replaces the terminals with a listing that carries no seq (`terminal.list`). The seq stays, so
    /// events after it still apply and stale ones are still dropped.
    public func applyListing(terminals: [JSONValue]) {
        applySnapshot(seq: seq, terminals: terminals)
    }

    /// Applies one event. Returns false when it is stale (seq not above the last applied).
    @discardableResult
    public func apply(_ event: HerdrEvent) -> Bool {
        guard event.seq > seq else { return false }
        seq = event.seq
        switch event.type {
        case "removed":
            if let a = event.terminal {
                raw[a] = nil
                decoded[a] = nil
                order.removeAll { $0 == a }
                if let i = terminals.firstIndex(where: { $0.address == a }) { terminals.remove(at: i) }
            }
        case "doc":
            break  // the connection refetches the layout
        default:
            guard let a = event.terminal else { break }
            let patch = Self.patch(for: event)
            if let existing = raw[a] {
                raw[a] = existing.merging(patch)
            } else {
                var data = patch
                data["address"] = .string(a)
                raw[a] = .object(data)
                order.append(a)
            }
            update(a)
        }
        return true
    }

    /// The terminal fields an event changes. Most events' `data` is a patch of terminal fields, but a
    /// `foreground` event's `data` is the new foreground itself, `finished` carries no `state`
    /// (and the program is gone), and a `turn` event's `state` is the turn's outcome, not the terminal's.
    static func patch(for event: HerdrEvent) -> [String: JSONValue] {
        switch event.type {
        case "foreground": ["foreground": event.data.isEmpty ? .null : .object(event.data)]
        case "finished": event.data.merging(["state": .string("finished"), "foreground": .null]) { _, new in new }
        case "turn": event.data.filter { $0.key != "state" }
        default: event.data
        }
    }

    public func setLayout(_ layout: HerdrLayout) { self.layout = layout }

    public func terminal(_ id: String) -> Terminal? { terminals.first { $0.address == id } }

    public var agents: [Terminal] { terminals.filter(\.isClaudeAgent) }

    public var groups: AgentGroups { AgentGroups.make(from: terminals) }

    /// Decodes one terminal and puts it in place, leaving `terminals` untouched when its value didn't change
    /// (status events arrive often while agents work; decoding every terminal on each one adds up).
    private func update(_ a: String) {
        if let t = try? raw[a]?.decode(Terminal.self) { decoded[a] = t }
        guard let t = decoded[a] else { return }
        if let i = terminals.firstIndex(where: { $0.address == a }) {
            if terminals[i] != t { terminals[i] = t }
        } else {
            // First good decode: insert where `order` puts it among the decodable terminals.
            let position = order.prefix { $0 != a }.count { decoded[$0] != nil }
            terminals.insert(t, at: min(position, terminals.count))
        }
    }

    private func rebuild() {
        // A patch that makes a terminal undecodable keeps its last good value.
        let rebuilt = order.compactMap { a in
            if let t = try? raw[a]?.decode(Terminal.self) { decoded[a] = t }
            return decoded[a]
        }
        // An unchanged snapshot (a reconnect) doesn't re-render every screen reading `terminals`.
        if rebuilt != terminals { terminals = rebuilt }
    }
}

extension HerdrStore {
    /// `map(terminal(id))` now, then again each time it changes. Reading through this, instead of `terminals`,
    /// keeps a screen from re-rendering on events for other terminals or for fields it doesn't show.
    /// The stream ends when its consumer stops iterating (task cancelled).
    public func watch<Value: Equatable & Sendable>(_ id: String, _ map: @escaping @MainActor (Terminal?) -> Value) -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        let watch = TerminalWatch(store: self, id: id, map: map, continuation: continuation)
        continuation.onTermination = { _ in Task { @MainActor in watch.stop() } }
        watch.changed()
        return stream
    }

    /// `map(self)` now, then again each time it changes. For whole-store views (the inbox, banners) that need only
    /// a projection: events that leave the projection unchanged don't wake the consumer.
    public func watchAll<Value: Equatable & Sendable>(_ map: @escaping @MainActor (HerdrStore) -> Value) -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        let watch = StoreWatch(store: self, map: map, continuation: continuation)
        continuation.onTermination = { _ in Task { @MainActor in watch.stop() } }
        watch.changed()
        return stream
    }
}

@MainActor
final class TerminalWatch<Value: Equatable & Sendable> {
    private let store: HerdrStore
    private let id: String
    private let map: @MainActor (Terminal?) -> Value
    private let continuation: AsyncStream<Value>.Continuation
    private var last: Value?
    private var stopped = false

    init(store: HerdrStore, id: String, map: @escaping @MainActor (Terminal?) -> Value, continuation: AsyncStream<Value>.Continuation) {
        self.store = store; self.id = id; self.map = map; self.continuation = continuation
    }

    /// Reads the value under observation tracking; any change to `terminals` calls this again.
    func changed() {
        guard !stopped else { return }
        let value = withObservationTracking { map(store.terminal(id)) } onChange: {
            Task { @MainActor in self.changed() }
        }
        if value != last {
            last = value
            continuation.yield(value)
        }
    }

    func stop() { stopped = true }
}

@MainActor
final class StoreWatch<Value: Equatable & Sendable> {
    private let store: HerdrStore
    private let map: @MainActor (HerdrStore) -> Value
    private let continuation: AsyncStream<Value>.Continuation
    private var last: Value?
    private var stopped = false

    init(store: HerdrStore, map: @escaping @MainActor (HerdrStore) -> Value, continuation: AsyncStream<Value>.Continuation) {
        self.store = store; self.map = map; self.continuation = continuation
    }

    func changed() {
        guard !stopped else { return }
        let value = withObservationTracking { map(store) } onChange: {
            Task { @MainActor in self.changed() }
        }
        if value != last {
            last = value
            continuation.yield(value)
        }
    }

    func stop() { stopped = true }
}

extension AgentGroups {
    /// Needs you (blocked), Working, Done (finished a turn nobody has seen: `herdr.seen` < `turn`), Idle.
    /// Each group newest status first. Only Claude agents.
    public static func make(from terminals: [Terminal]) -> AgentGroups {
        var g = AgentGroups(needsYou: [], working: [], done: [], idle: [])
        for t in terminals where t.isClaudeAgent {
            switch t.status?.phase {
            case .blocked: g.needsYou.append(t)
            case .working: g.working.append(t)
            case .done, .error:
                if t.isUnseen { g.done.append(t) } else { g.idle.append(t) }
            default: g.idle.append(t)
            }
        }
        let newest: (Terminal, Terminal) -> Bool = { ($0.statusMs ?? 0) > ($1.statusMs ?? 0) }
        g.needsYou.sort(by: newest); g.working.sort(by: newest); g.done.sort(by: newest); g.idle.sort(by: newest)
        return g
    }
}

extension HerdrStore {
    /// True once the layout has the space, false at `timeout` (or for no id). A new space shows up in the
    /// layout a moment after its terminal starts.
    public func waitForSpace(_ id: String, timeout: Duration) async -> Bool {
        guard !id.isEmpty else { return false }
        if layout.space(id: id) != nil { return true }
        let laidOut = watchAll { $0.layout.space(id: id) != nil }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await present in laidOut where present { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}
