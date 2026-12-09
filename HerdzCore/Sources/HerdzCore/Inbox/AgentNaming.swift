import Foundation

/// Where an agent sits: its space and, when the space has more than one agent, its position there.
public struct AgentPlace: Equatable, Sendable {
    /// Colour key: the space id, else the shown name (an agent outside every space).
    public var spaceKey: String
    public var spaceName: String
    public var ordinal: Int?
    public init(spaceKey: String, spaceName: String, ordinal: Int?) {
        self.spaceKey = spaceKey; self.spaceName = spaceName; self.ordinal = ordinal
    }
    /// "acme-web · 2".
    public var text: String { AgentNaming.place(space: spaceName, ordinal: ordinal) }
}

/// One name for an agent on every screen: Claude's session title, with its place ("acme-web · 1")
/// below; with no session title the place is the name.
public enum AgentNaming {
    /// "acme-web · 2", or just the space when it has one agent.
    public static func place(space: String, ordinal: Int?) -> String {
        ordinal.map { "\(space) · \($0)" } ?? space
    }

    /// For VoiceOver: the middle dot becomes a pause instead of being read out.
    public static func spoken(_ text: String) -> String { text.replacingOccurrences(of: " · ", with: ", ") }

    /// Every terminal's place, keyed by address. Agents are numbered within a space only when it has several.
    public static func places(terminals: [Terminal], layout: HerdrLayout) -> [String: AgentPlace] {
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
        var out: [String: AgentPlace] = [:]
        for t in terminals {
            let location = layout.location(of: t)
            let name = location.flatMap { names[$0.spaceID] }
                ?? SpaceNames.wherePrefix(t.labels["where"])
                ?? Inbox.cwdName(t.cwd)
            out[t.address] = AgentPlace(spaceKey: location?.spaceID ?? name, spaceName: name, ordinal: ordinals[t.address])
        }
        return out
    }
}
