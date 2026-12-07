import Foundation

/// The folder field of "New space". The Mac's paths are absolute; `~` would expand to the phone's home, so it is refused.
public enum NewSpaceFolder {
    /// Where the field starts: the parent of the first space's folder, with a trailing slash.
    public static func suggestion(for spaces: [Space]) -> String {
        guard let folder = spaces.first?.folder, folder.hasPrefix("/") else { return "/Users/" }
        let parent = (folder as NSString).deletingLastPathComponent
        return parent == "/" ? "/" : parent + "/"
    }

    public static func normalized(_ input: String) -> String {
        var path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    public static func problem(_ input: String) -> String? {
        let path = normalized(input)
        if path.isEmpty { return "Enter a folder." }
        if !path.hasPrefix("/") { return "Enter the full path, starting with /." }
        return nil
    }
}

/// "New space" was asked for a folder the Mac doesn't have; nothing was started.
public enum NewSpaceError: Error, Equatable, Sendable {
    case noFolder(String)

    public var message: String {
        switch self {
        case .noFolder(let path): "There's no folder at \(path) on your Mac."
        }
    }
}
