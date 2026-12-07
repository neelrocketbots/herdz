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
    public var lastSeenTurn: [String: UInt64] = [:]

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
            }
        case "doc":
            break  // the connection refetches the layout
        default:
            guard let a = event.terminal else { break }
            if let existing = raw[a] {
                raw[a] = existing.merging(event.data)
            } else {
                var data = event.data
                data["address"] = .string(a)
                raw[a] = .object(data)
                order.append(a)
            }
        }
        rebuild()
        return true
    }

    public func setLayout(_ layout: HerdrLayout) { self.layout = layout }

    public func terminal(_ id: String) -> Terminal? { terminals.first { $0.address == id } }

    public var agents: [Terminal] { terminals.filter(\.isClaudeAgent) }

    public var groups: AgentGroups {
        var g = AgentGroups(needsYou: [], working: [], done: [], idle: [])
        for t in agents {
            switch t.status?.phase {
            case .blocked: g.needsYou.append(t)
            case .working: g.working.append(t)
            case .done, .error:
                if t.turn > (lastSeenTurn[t.address] ?? 0) { g.done.append(t) } else { g.idle.append(t) }
            default: g.idle.append(t)
            }
        }
        let newest: (Terminal, Terminal) -> Bool = { ($0.statusMs ?? 0) > ($1.statusMs ?? 0) }
        g.needsYou.sort(by: newest); g.working.sort(by: newest); g.done.sort(by: newest); g.idle.sort(by: newest)
        return g
    }

    public func markSeen(_ id: String) {
        if let t = terminal(id) { lastSeenTurn[id] = t.turn }
    }

    private func rebuild() {
        // A patch that makes a terminal undecodable keeps its last good value.
        terminals = order.compactMap { a in
            if let t = try? raw[a]?.decode(Terminal.self) { decoded[a] = t }
            return decoded[a]
        }
    }
}
