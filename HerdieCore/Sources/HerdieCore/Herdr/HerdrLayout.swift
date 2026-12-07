import Foundation

public struct HerdrLayout: Sendable, Equatable {
    public var spaces: [Space]
    public static let empty = HerdrLayout(spaces: [])

    public init(spaces: [Space]) { self.spaces = spaces }

    /// `doc` is the `value` of `doc.get {name: "herdr-app"}`; null when never written.
    public init(doc: JSONValue) throws {
        guard let spaces = doc["spaces"] else { self.spaces = []; return }
        self.spaces = try spaces.decode(Lossy<Space>.self).items
    }
}

/// An array that skips entries that fail to decode, so one bad space or tab doesn't lose the layout.
struct Lossy<Element: Decodable>: Decodable {
    var items: [Element]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if let item = try? c.decode(Element.self) {
                out.append(item)
            } else {
                _ = try c.decode(JSONValue.self)   // step past it, whatever it is
            }
        }
        items = out
    }
}

public struct Space: Decodable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var folder: String
    public var tabs: [Tab]

    enum CodingKeys: String, CodingKey { case id, name, folder, tabs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        tabs = try c.decodeIfPresent(Lossy<Tab>.self, forKey: .tabs)?.items ?? []
    }

    public var displayName: String { name.isEmpty ? (folder as NSString).lastPathComponent : name }
}

public struct Tab: Decodable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var root: PaneNode

    enum CodingKeys: String, CodingKey { case id, name, root }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        root = try c.decode(PaneNode.self, forKey: .root)
    }
}

public indirect enum PaneNode: Decodable, Sendable, Equatable {
    case pane(id: String, terminal: String?, weight: Double)
    case split(id: String, axis: Axis, weight: Double, children: [PaneNode])

    public enum Axis: String, Sendable, Equatable { case row, column }

    enum CodingKeys: String, CodingKey { case id, type, size, content, children }
    struct Size: Decodable { var weight: Double? }
    struct Content: Decodable { var terminal: String? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let weight = try c.decodeIfPresent(Size.self, forKey: .size)?.weight ?? 1
        let type = try c.decode(String.self, forKey: .type)
        if let axis = Axis(rawValue: type) {
            self = .split(id: id, axis: axis, weight: weight, children: try c.decodeIfPresent([PaneNode].self, forKey: .children) ?? [])
        } else {
            self = .pane(id: id, terminal: try c.decodeIfPresent(Content.self, forKey: .content)?.terminal, weight: weight)
        }
    }

    public var terminalIDs: [String] {
        switch self {
        case .pane(_, let t, _): t.map { [$0] } ?? []
        case .split(_, _, _, let children): children.flatMap(\.terminalIDs)
        }
    }
}
