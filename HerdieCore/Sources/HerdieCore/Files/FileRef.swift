import Foundation

/// A file mentioned in chat: its path as written (absolute, `~/…`, or relative to the agent's cwd)
/// and an optional line to jump to.
public struct FileRef: Hashable, Sendable, Identifiable {
    public var path: String
    public var line: Int?
    public init(path: String, line: Int? = nil) { self.path = path; self.line = line }

    public var id: String { "\(path)#\(line ?? 0)" }

    public static let scheme = "herdie-file"

    /// `herdie-file://open?path=<path>&line=<n>`: how a file ref travels through a rendered markdown link.
    public var url: URL {
        var c = URLComponents()
        c.scheme = Self.scheme
        c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: path)] + (line.map { [URLQueryItem(name: "line", value: String($0))] } ?? [])
        return c.url!
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let path = items.first(where: { $0.name == "path" })?.value, !path.isEmpty else { return nil }
        self.path = path
        self.line = Self.positiveLine(items.first(where: { $0.name == "line" })?.value)
    }

    /// A line number from digits only, greater than zero. Anything else (`-3`, `+3`, `0`, overflow) is nil.
    static func positiveLine(_ text: String?) -> Int? {
        guard let text, !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let n = Int(text), n > 0 else { return nil }
        return n
    }

    /// A code span's text or a link destination read as a file reference, or nil when it doesn't look
    /// like a file. Accepts `path`, `path:12`, `path:12:5`, `path#L12`, `path#L12-L20` and `file:///abs`.
    /// Rejects other URL schemes, whitespace, and dotted code such as `self.items` (no `/` and no known extension).
    public static func parse(_ token: String) -> FileRef? {
        var s = token.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("file://") { s = String(s.dropFirst("file://".count)).removingPercentEncoding ?? "" }
        guard !s.isEmpty, !s.contains("://"), !s.hasPrefix("mailto:"), !s.contains(where: \.isWhitespace) else { return nil }
        var line: Int?
        // An invalid line (zero, overflow, not a number) keeps the path and drops the line.
        if let hash = s.range(of: "#L", options: .backwards) {
            line = positiveLine(String(s[hash.upperBound...].prefix(while: \.isNumber)))
            s = String(s[..<hash.lowerBound])
        } else if let colon = s.firstIndex(of: ":") {
            let tail = s[s.index(after: colon)...]
            guard tail.allSatisfy({ $0.isNumber || $0 == ":" }) else { return nil }
            line = positiveLine(String(tail.prefix(while: \.isNumber)))
            s = String(s[..<colon])
        }
        guard looksLikeFile(s) else { return nil }
        return FileRef(path: s, line: line)
    }

    static let knownExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "rs", "go", "py", "rb", "js", "jsx", "ts", "tsx",
        "mjs", "cjs", "vue", "svelte", "java", "kt", "kts", "scala", "cs", "php", "dart", "sh", "bash", "zsh",
        "fish", "lua", "sql", "json", "jsonl", "yml", "yaml", "toml", "ini", "xml", "plist", "html", "css",
        "scss", "less", "md", "markdown", "txt", "log", "csv", "lock", "gradle", "png", "jpg", "jpeg", "gif",
        "heic", "webp", "svg", "pdf", "xcconfig", "pbxproj", "entitlements", "strings", "storyboard", "xib",
        "proto", "graphql", "tf",
    ]
    static let knownNames: Set<String> = [
        "Makefile", "Dockerfile", "Gemfile", "Podfile", "Rakefile", "Procfile", "Brewfile", "Justfile",
        "LICENSE", "README", ".gitignore", ".env", ".zshrc",
    ]

    static func looksLikeFile(_ path: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-~@+,"))
        guard path.unicodeScalars.allSatisfy(allowed.contains), !path.hasSuffix("/") else { return false }
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        if knownNames.contains(name) { return true }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...]
        guard !ext.isEmpty, ext.count <= 12, ext.contains(where: \.isLetter),
              ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return knownExtensions.contains(ext.lowercased()) || path.contains("/")
    }
}

public enum FilePaths {
    /// The absolute path on the Mac for a path from chat. `~` and `~/…` start at `home`; relative paths
    /// at `cwd`. `.` and `..` are folded as text: the file is on the Mac, not on this device.
    public static func resolve(_ path: String, cwd: String, home: String) -> String {
        let joined: String
        if path == "~" { joined = home }
        else if path.hasPrefix("~/") { joined = home + "/" + path.dropFirst(2) }
        else if path.hasPrefix("/") { joined = path }
        else { joined = cwd + "/" + path }
        var parts: [Substring] = []
        for part in joined.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// `path` relative to `cwd` when it is plainly inside it (absolute, no `.` or `..` parts, no `//`), else nil.
    /// For showing only: what is approved is always the full path.
    public static func relative(_ path: String, to cwd: String?) -> String? {
        guard let cwd, cwd.hasPrefix("/"), path.hasPrefix("/") else { return nil }
        let base = cwd.hasSuffix("/") ? cwd : cwd + "/"
        guard base.count > 1, path.hasPrefix(base) else { return nil }
        let rest = String(path.dropFirst(base.count))
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false)
        guard !rest.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return rest
    }

    /// The Mac user's home from a Claude config dir (`/Users/x/.claude3` → `/Users/x`).
    /// Config dirs are found as `$HOME/.claude*`, so the parent is always home.
    public static func home(configDir: String) -> String {
        (configDir as NSString).deletingLastPathComponent
    }

    /// The folder a file is in, for resolving links inside a previewed markdown file.
    public static func directory(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }
}

public enum FileKind: Equatable, Sendable {
    case text, markdown, image

    public static func of(path: String) -> FileKind {
        switch (path as NSString).pathExtension.lowercased() {
        case "md", "markdown": .markdown
        case "png", "jpg", "jpeg", "gif", "heic", "webp": .image
        default: .text
        }
    }
}
