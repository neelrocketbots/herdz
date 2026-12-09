import Foundation

/// One pane of a tab thumbnail, in a unit square (0…1 on both axes).
public struct PaneRect: Equatable, Sendable {
    public var paneID: String
    public var terminal: String?
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(paneID: String, terminal: String?, x: Double, y: Double, width: Double, height: Double) {
        self.paneID = paneID; self.terminal = terminal; self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public enum PaneGeometry {
    /// Every leaf pane's rectangle. A `row` lays its children left to right, a `column` top to bottom,
    /// each sized by its weight. A zero, negative or non-finite weight counts as 1.
    public static func rects(_ node: PaneNode) -> [PaneRect] { rects(node, x: 0, y: 0, width: 1, height: 1) }

    private static func rects(_ node: PaneNode, x: Double, y: Double, width: Double, height: Double) -> [PaneRect] {
        switch node {
        case .pane(let id, let terminal, _):
            return [PaneRect(paneID: id, terminal: terminal, x: x, y: y, width: width, height: height)]
        case .split(_, let axis, _, let children):
            guard !children.isEmpty else { return [] }
            let weights = children.map { $0.weight.isFinite && $0.weight > 0 ? $0.weight : 1 }
            let total = weights.reduce(0, +)
            var out: [PaneRect] = []
            var offset = 0.0
            for (child, weight) in zip(children, weights) {
                let share = weight / total
                switch axis {
                case .row: out += rects(child, x: x + offset * width, y: y, width: width * share, height: height)
                case .column: out += rects(child, x: x, y: y + offset * height, width: width, height: height * share)
                }
                offset += share
            }
            return out
        }
    }
}

public struct TabThumbnail: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var rects: [PaneRect]
    /// An agent in this tab is working: the thumbnail is tinted.
    public var isWorking: Bool
}

public struct SpaceRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var folder: String
    public var tabs: [TabThumbnail]
    /// Anything in the space is working: the row shows a spinner.
    public var isWorking: Bool
    /// An agent in the space is blocked on you: the row shows a hand.
    public var needsYou: Bool
    /// Where it is ("Dev/web"), only when another space has the same name.
    public var detail: String? = nil
}

public enum SpacesList {
    public static func rows(layout: HerdrLayout, terminals: [Terminal]) -> [SpaceRow] {
        var rows = plainRows(layout: layout, terminals: terminals)
        for indices in Dictionary(grouping: rows.indices, by: { rows[$0].name }).values where indices.count > 1 {
            for (i, detail) in zip(indices, distinguishing(indices.map { rows[$0].folder })) { rows[i].detail = detail }
        }
        return rows
    }

    /// The rows whose name, folder or a tab's title contains the query (case and accents ignored).
    public static func filter(_ rows: [SpaceRow], query: String) -> [SpaceRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return rows }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return rows.filter { row in
            ([row.name, row.folder] + row.tabs.map(\.title)).contains { $0.range(of: q, options: options) != nil }
        }
    }

    /// For each path, its shortest tail (two parts or more) that no other path in the list ends with.
    /// Nil where the paths are the same.
    public static func distinguishing(_ paths: [String]) -> [String?] {
        guard paths.count > 1 else { return paths.map { _ in nil } }
        let parts = paths.map { $0.split(separator: "/").map(String.init) }
        return parts.enumerated().map { i, mine in
            guard mine.count >= 1 else { return nil }
            for k in min(2, mine.count)...mine.count {
                let tail = mine.suffix(k)
                let clash = parts.enumerated().contains { j, other in j != i && other.suffix(k) == tail }
                if !clash { return tail.joined(separator: "/") }
            }
            return nil
        }
    }

    private static func plainRows(layout: HerdrLayout, terminals: [Terminal]) -> [SpaceRow] {
        let working = Set(terminals.filter { $0.status?.phase == .working }.map(\.address))
        let blocked = Set(terminals.filter { $0.isClaudeAgent && $0.status?.phase == .blocked }.map(\.address))
        return layout.spaces.map { space in
            let tabs = space.tabs.enumerated().map { i, tab in
                TabThumbnail(
                    id: tab.id,
                    title: tab.title(at: i, terminals: terminals),
                    rects: PaneGeometry.rects(tab.root),
                    isWorking: tab.root.terminalIDs.contains(where: working.contains)
                )
            }
            return SpaceRow(
                id: space.id,
                name: SpaceNames.name(of: space, terminals: terminals),
                folder: space.folder,
                tabs: tabs,
                isWorking: tabs.contains(where: \.isWorking),
                needsYou: space.terminalIDs.contains(where: blocked.contains)
            )
        }
    }
}
