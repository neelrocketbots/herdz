import Foundation

public struct InboxRow: Equatable, Sendable, Identifiable {
    public var id: String
    /// Colour key: the space id, else the shown name (an agent outside every space).
    public var spaceKey: String
    public var spaceName: String
    /// "/ N": the agent's position among its space's agents, only when the space has more than one.
    public var ordinal: Int?
    /// What a blocked agent asks for; else Claude's session title, else Herdr's status message.
    public var title: String
    public var isWorking: Bool
    public var statusMs: UInt64?

    public init(id: String, spaceKey: String, spaceName: String, ordinal: Int?, title: String, isWorking: Bool, statusMs: UInt64?) {
        self.id = id; self.spaceKey = spaceKey; self.spaceName = spaceName; self.ordinal = ordinal
        self.title = title; self.isWorking = isWorking; self.statusMs = statusMs
    }

    /// "acme-web / 2": the number only when the space has more than one agent.
    public var heading: String { ordinal.map { "\(spaceName) / \($0)" } ?? spaceName }
}

public struct InboxSections: Equatable, Sendable {
    public var needsYou: [InboxRow] = []
    public var working: [InboxRow] = []
    public var done: [InboxRow] = []
    public var idle: [InboxRow] = []
    public init() {}
    public init(needsYou: [InboxRow], working: [InboxRow], done: [InboxRow], idle: [InboxRow]) {
        self.needsYou = needsYou; self.working = working; self.done = done; self.idle = idle
    }
    public var isEmpty: Bool { needsYou.isEmpty && working.isEmpty && done.isEmpty && idle.isEmpty }
    public func row(id: String) -> InboxRow? { (needsYou + working + done + idle).first { $0.id == id } }
}

public enum Inbox {
    /// Idle rows shown before "Show N more".
    public static let idlePreviewCount = 3

    public static func sections(terminals: [Terminal], layout: HerdrLayout, query: String = "") -> InboxSections {
        let groups = AgentGroups.make(from: terminals)
        let agentIDs = Set(terminals.filter(\.isClaudeAgent).map(\.address))
        var names: [String: String] = [:]
        var ordinals: [String: Int] = [:]
        for space in layout.spaces {
            names[space.id] = SpaceNames.name(of: space, terminals: terminals)
            let agents = space.terminalIDs.filter { agentIDs.contains($0) }
            if agents.count > 1 {
                for (i, id) in agents.enumerated() { ordinals[id] = i + 1 }
            }
        }

        func row(_ t: Terminal) -> InboxRow {
            let request = t.status?.phase == .blocked ? t.status?.msg.flatMap { $0.isEmpty ? nil : $0 } : nil
            let location = layout.location(of: t)
            let name = location.flatMap { names[$0.spaceID] }
                ?? SpaceNames.wherePrefix(t.labels["where"])
                ?? Self.cwdName(t.cwd)
            return InboxRow(
                id: t.address,
                spaceKey: location?.spaceID ?? name,
                spaceName: name,
                ordinal: ordinals[t.address],
                title: request ?? (t.title.isEmpty ? (t.status?.msg ?? "") : t.title),
                isWorking: t.status?.phase == .working,
                statusMs: t.statusMs
            )
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ r: InboxRow) -> Bool {
            guard !q.isEmpty else { return true }
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            return r.spaceName.range(of: q, options: options) != nil || r.title.range(of: q, options: options) != nil
        }
        func rows(_ ts: [Terminal]) -> [InboxRow] { ts.map(row).filter(matches) }

        return InboxSections(needsYou: rows(groups.needsYou), working: rows(groups.working), done: rows(groups.done), idle: rows(groups.idle))
    }

    /// The last path component of a cwd; "" for "/" or an empty path.
    static func cwdName(_ cwd: String) -> String {
        let last = (cwd as NSString).lastPathComponent
        return last == "/" ? "" : last
    }

    /// Idle collapses to three rows plus "Show N more", except when expanded or while searching.
    public static func idleRows(_ idle: [InboxRow], expanded: Bool, searching: Bool) -> (shown: [InboxRow], hidden: Int) {
        guard !expanded, !searching, idle.count > idlePreviewCount else { return (idle, 0) }
        return (Array(idle.prefix(idlePreviewCount)), idle.count - idlePreviewCount)
    }
}

/// What the inbox shows depends on: the terminals, with a titled agent's progress message blanked (it changes on
/// nearly every event and isn't shown; a blocked agent's request is kept), and the layout. Equal inputs mean equal sections.
public struct InboxInputs: Equatable, Sendable {
    public var terminals: [Terminal]
    public var layout: HerdrLayout
    public init(terminals: [Terminal], layout: HerdrLayout) { self.terminals = terminals; self.layout = layout }
}

extension Inbox {
    public static func inputs(terminals: [Terminal], layout: HerdrLayout) -> InboxInputs {
        InboxInputs(terminals: terminals.map { t in
            var t = t
            // A blocked agent's message is its request, which the row shows.
            if !t.title.isEmpty, t.status?.phase != .blocked { t.status?.msg = nil }
            return t
        }, layout: layout)
    }

    public static func sections(_ inputs: InboxInputs, query: String = "") -> InboxSections {
        sections(terminals: inputs.terminals, layout: inputs.layout, query: query)
    }
}
