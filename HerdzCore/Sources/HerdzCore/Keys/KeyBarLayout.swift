import Foundation

/// One slot in a key bar: a key, or a sticky modifier.
public enum KeyBarItem: Hashable, Sendable {
    case key(TerminalKey)
    case ctrl
    case alt

    public init?(rawValue: String) {
        switch rawValue {
        case "ctrl": self = .ctrl
        case "alt": self = .alt
        default:
            guard let key = TerminalKey(rawValue: rawValue) else { return nil }
            self = .key(key)
        }
    }

    public var rawValue: String {
        switch self {
        case .ctrl: "ctrl"
        case .alt: "alt"
        case .key(let key): key.rawValue
        }
    }
}

/// The user's key bar (Settings › Key bar), shared by chat and the Terminal screen.
public enum KeyBarLayout {
    public static let standard: [KeyBarItem] = [
        .key(.esc), .ctrl, .alt, .key(.tab), .key(.shiftTab),
        .key(.left), .key(.up), .key(.down), .key(.right), .key(.enter), .key(.ctrlC),
    ]

    /// Everything a bar can hold, in the editor's order.
    public static let catalog: [KeyBarItem] = [.ctrl, .alt] + TerminalKey.allCases.map(KeyBarItem.key)

    /// Saved names back to items: unknown names and repeats are dropped; nothing left is the standard bar.
    public static func decode(_ raw: [String]?) -> [KeyBarItem] {
        guard let raw else { return standard }
        var seen = Set<KeyBarItem>()
        let items = raw.compactMap(KeyBarItem.init(rawValue:)).filter { seen.insert($0).inserted }
        return items.isEmpty ? standard : items
    }

    public static func encode(_ items: [KeyBarItem]) -> [String] { items.map(\.rawValue) }

    /// Catalog items not in `bar`, for the editor's "More" list.
    public static func available(in bar: [KeyBarItem]) -> [KeyBarItem] { catalog.filter { !bar.contains($0) } }

    /// `bar` without `offsets`, unless that would leave it empty.
    public static func removing(_ offsets: IndexSet, from bar: [KeyBarItem]) -> [KeyBarItem] {
        let kept = bar.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        return kept.isEmpty ? bar : kept
    }
}
