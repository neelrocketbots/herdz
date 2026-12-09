import Foundation

public struct PaneRef: Equatable, Sendable, Identifiable {
    public var paneID: String
    public var terminal: String
    public var id: String { paneID }
    public init(paneID: String, terminal: String) { self.paneID = paneID; self.terminal = terminal }
}

extension PaneNode {
    /// Leaves that hold a terminal, depth-first in child order (the order they read on the Mac).
    public var panes: [PaneRef] {
        switch self {
        case .pane(let id, let terminal, _): terminal.map { [PaneRef(paneID: id, terminal: $0)] } ?? []
        case .split(_, _, _, let children): children.flatMap(\.panes)
        }
    }

    public var weight: Double {
        switch self {
        case .pane(_, _, let w), .split(_, _, let w, _): w
        }
    }
}

extension Space {
    /// Every terminal in the space, tab by tab, in layout order.
    public var terminalIDs: [String] { tabs.flatMap(\.root.terminalIDs) }
}

extension Tab {
    /// The chip label: the tab's name, or its 1-based position when it has none.
    public func title(at index: Int) -> String { name.isEmpty ? "\(index + 1)" : name }

    /// The chip label with the terminals known: the tab's name, else what its first pane runs (the agent's
    /// session title, or the program), else its position. A bare "1" said nothing about the tab.
    public func title(at index: Int, terminals: [Terminal]) -> String {
        if !name.isEmpty { return name }
        return self.terminals(in: terminals).first?.paneTitle ?? title(at: index)
    }

    /// The tab's terminals in layout order. Panes whose terminal isn't in `all` (just removed, or not seen yet) are skipped.
    public func terminals(in all: [Terminal]) -> [Terminal] {
        let byID = Dictionary(all.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        return root.panes.compactMap { byID[$0.terminal] }
    }
}

/// SwiftUI has its own `Tab`, and `HerdieCore.Tab` resolves to the `HerdieCore` enum, so app code names Herdr's tab this way.
public typealias HerdrTab = Tab

public struct TerminalLocation: Equatable, Sendable {
    public var spaceID: String
    public var tabID: String?
    public init(spaceID: String, tabID: String?) { self.spaceID = spaceID; self.tabID = tabID }
}

extension HerdrLayout {
    public func space(id: String) -> Space? { spaces.first { $0.id == id } }

    /// Where a terminal sits. The pane trees win (they are what the Mac shows); otherwise its
    /// `herdr.space` / `herdr.tab` labels, if that space exists.
    public func location(of terminal: Terminal) -> TerminalLocation? {
        for space in spaces {
            for tab in space.tabs where tab.root.terminalIDs.contains(terminal.address) {
                return TerminalLocation(spaceID: space.id, tabID: tab.id)
            }
        }
        if let id = terminal.spaceID, space(id: id) != nil {
            return TerminalLocation(spaceID: id, tabID: terminal.tabID)
        }
        return nil
    }
}

public enum SpaceNames {
    /// "Dev / 1" → "Dev". Herdr writes `where` as "<space> / <tab>", so the prefix is the desktop's own name for the space.
    /// Split at the first " / ": folder-derived names can't contain "/".
    public static func wherePrefix(_ label: String?) -> String? {
        guard let label, let range = label.range(of: " / ") else { return nil }
        let prefix = label[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? nil : prefix
    }

    /// The space's own name; else what the Mac shows (the `where` prefix of its first labelled terminal);
    /// else the folder's last part. Spike: the folder alone is wrong for some spaces (research/spikes-plan3.md).
    public static func name(of space: Space, terminals: [Terminal]) -> String {
        if !space.name.isEmpty { return space.name }
        let byID = Dictionary(terminals.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        for id in space.terminalIDs {
            if let prefix = wherePrefix(byID[id]?.labels["where"]) { return prefix }
        }
        return space.displayName
    }
}
