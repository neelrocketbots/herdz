import Foundation

public enum Frontmatter {
    public static let summaryLimit = 120

    /// `key: value`, `key: "value"`, or a `>` / `|` block of indented lines (joined with spaces). Cut to `summaryLimit`.
    public static func value(_ key: String, in lines: [String]) -> String? {
        guard let i = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
        var v = lines[i].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        if [">", "|", ">-", "|-", ">+", "|+"].contains(v) {
            // The block runs until a line that is neither indented nor blank, so paragraph breaks stay inside it.
            var body = Array(lines[(i + 1)...].prefix {
                $0.hasPrefix(" ") || $0.hasPrefix("\t") || $0.trimmingCharacters(in: .whitespaces).isEmpty
            })
            while let l = body.last, l.trimmingCharacters(in: .whitespaces).isEmpty { body.removeLast() }
            v = body.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        }
        if v.count >= 2, let f = v.first, f == "\"" || f == "'", v.last == f { v = String(v.dropFirst().dropLast()) }
        v = v.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !v.isEmpty else { return nil }
        return v.count > summaryLimit ? String(v.prefix(summaryLimit - 1)) + "…" : v
    }
}

public struct CatalogFile: Equatable, Sendable {
    public var tag: String
    public var root: String
    public var path: String
    public var frontmatter: [String]
    public init(tag: String, root: String, path: String, frontmatter: [String]) {
        self.tag = tag; self.root = root; self.path = path; self.frontmatter = frontmatter
    }
}

/// Custom slash commands and skills on the Mac, read with at most two `machine.exec` calls and cached per
/// (config dir, cwd) for `ttl`. Built-ins are always included, so the list is never empty.
public actor SlashCatalog {
    public static let ttl: Duration = .seconds(300)

    struct Root: Sendable {
        enum Kind: Sendable { case commands, skills, json }
        var tag: String
        var dir: String
        var kind: Kind
    }

    private struct Key: Hashable { let configDir: String; let cwd: String }
    private var cache: [Key: (commands: [SlashCommand], at: ContinuousClock.Instant)] = [:]
    private var inFlight: [Key: Task<[SlashCommand]?, Never>] = [:]
    /// When a read last failed: no new read until `ttl` has passed (a dead link must not exec on every "/").
    private var failedAt: [Key: ContinuousClock.Instant] = [:]
    private let runner: any CommandRunner
    private let now: @Sendable () -> ContinuousClock.Instant

    public init(runner: any CommandRunner, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.runner = runner
        self.now = now
    }

    public func cached(configDir: String, cwd: String) -> [SlashCommand]? { cache[Key(configDir: configDir, cwd: cwd)]?.commands }

    public func load(configDir: String, cwd: String) async -> [SlashCommand] {
        let key = Key(configDir: configDir, cwd: cwd)
        if let hit = cache[key], now() - hit.at < Self.ttl { return hit.commands }
        if let failed = failedAt[key], now() - failed < Self.ttl { return cache[key]?.commands ?? BuiltinCommands.all }
        let task = inFlight[key] ?? Task { [runner] in await Self.read(runner: runner, configDir: configDir, cwd: cwd) }
        inFlight[key] = task
        let fresh = await task.value
        inFlight[key] = nil
        if let fresh { cache[key] = (fresh, now()); failedAt[key] = nil; return fresh }
        failedAt[key] = now()
        return cache[key]?.commands ?? BuiltinCommands.all
    }

    /// Nil when the first read failed (keep what is cached).
    static func read(runner: any CommandRunner, configDir: String, cwd: String) async -> [SlashCommand]? {
        // An empty cwd or config dir has no root: never turn it into `/.claude` or `/commands`.
        var a: [Root] = []
        if !cwd.isEmpty {
            let project = cwd.hasSuffix("/") ? cwd + ".claude" : cwd + "/.claude"
            a += [
                .init(tag: "project-commands", dir: project + "/commands", kind: .commands),
                .init(tag: "project-skills", dir: project + "/skills", kind: .skills),
                .init(tag: "project-settings", dir: project + "/settings.json", kind: .json),
                .init(tag: "local-settings", dir: project + "/settings.local.json", kind: .json),
            ]
        }
        if !configDir.isEmpty {
            a += [
                .init(tag: "user-commands", dir: configDir + "/commands", kind: .commands),
                .init(tag: "user-skills", dir: configDir + "/skills", kind: .skills),
                .init(tag: "installed", dir: configDir + "/plugins/installed_plugins.json", kind: .json),
                .init(tag: "settings", dir: configDir + "/settings.json", kind: .json),
            ]
        }
        guard !a.isEmpty else { return BuiltinCommands.all }
        guard let first = try? await runner.run(listScript(a), timeout: 15), first.code == 0 else { return nil }
        var (files, json) = parseOutput(first.stdoutText)
        let plugins = enabledPlugins(
            installed: json["installed"],
            settings: [json["settings"], json["project-settings"], json["local-settings"]],
            cwd: cwd)
        if !plugins.isEmpty {
            let b = plugins.flatMap { p in [
                Root(tag: "plugin-commands:" + p.name, dir: p.path + "/commands", kind: .commands),
                Root(tag: "plugin-skills:" + p.name, dir: p.path + "/skills", kind: .skills),
            ] }
            // Phase B failing still leaves the user's own commands.
            if let second = try? await runner.run(listScript(b), timeout: 15), second.code == 0 {
                files += parseOutput(second.stdoutText).files
            }
        }
        var seen = Set(BuiltinCommands.all.map(\.name))
        var out = BuiltinCommands.all
        // `files` is ordered project, user, plugins: the first of a name wins.
        for c in files.compactMap(command(from:)) where seen.insert(c.name).inserted { out.append(c) }
        return out
    }

    // MARK: - Script and parsing

    static let record: Character = "\u{1e}"
    static let unit: Character = "\u{1f}"

    /// POSIX `sh`: `machine.exec` runs the line under `sh -c`. Every path is single-quoted.
    static func listScript(_ roots: [Root]) -> String {
        var s = #"""
        fm() { awk 'NR==1{sub(/\r$/,""); if($0!="---")exit; next} {sub(/\r$/,"")} $0=="---"{exit} NR>60{exit} {print}' "$1" 2>/dev/null; }
        md() { [ -d "$2" ] || return 0; find -L "$2" -maxdepth "$4" -type f -name "$3" 2>/dev/null | head -n 400 |
          while IFS= read -r f; do case "$f" in *[[:cntrl:]]*) continue;; esac; printf '\036md\037%s\037%s\037%s\n' "$1" "$2" "$f"; fm "$f"; done; }
        js() { [ -f "$2" ] || return 0; printf '\036json\037%s\n' "$1"; head -c 262144 "$2"; printf '\n'; }

        """#
        for r in roots {
            let tag = ShellQuote.single(r.tag), dir = ShellQuote.single(r.dir)
            switch r.kind {
            case .commands: s += "md \(tag) \(dir) '*.md' 4\n"
            case .skills: s += "md \(tag) \(dir) SKILL.md 2\n"
            case .json: s += "js \(tag) \(dir)\n"
            }
        }
        return s
    }

    static func parseOutput(_ s: String) -> (files: [CatalogFile], json: [String: JSONValue]) {
        var files: [CatalogFile] = []
        var json: [String: JSONValue] = [:]
        for rec in s.split(separator: record, omittingEmptySubsequences: true) {
            var lines = rec.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard !lines.isEmpty else { continue }
            let head = lines.removeFirst().split(separator: unit, omittingEmptySubsequences: false).map(String.init)
            switch head.first {
            case "md" where head.count == 4:
                var fm = lines
                while let l = fm.last, l.isEmpty { fm.removeLast() }
                files.append(CatalogFile(tag: head[1], root: head[2], path: head[3], frontmatter: fm))
            case "json" where head.count == 2:
                if let v = try? JSONValue(parsing: lines.joined(separator: "\n")) { json[head[1]] = v }
            default: continue
            }
        }
        return (files, json)
    }

    /// Settings apply in order (user, project, local), so a later `false` wins.
    static func enabledPlugins(installed: JSONValue?, settings: [JSONValue?], cwd: String) -> [(name: String, path: String)] {
        var enabled: [String: Bool] = [:]
        for s in settings {
            guard case .object(let o)? = s?["enabledPlugins"] else { continue }
            for (k, v) in o { if case .bool(let b) = v { enabled[k] = b } }
        }
        var out: [(name: String, market: String, path: String)] = []
        for key in enabled.filter(\.value).keys {
            guard case .array(let entries)? = installed?["plugins"]?[key] else { continue }
            func path(_ e: JSONValue) -> String? { e["installPath"]?.stringValue }
            let scoped = entries.first { e in
                guard let scope = e["scope"]?.stringValue, scope == "project" || scope == "local",
                      let pp = e["projectPath"]?.stringValue else { return false }
                return cwd == pp || cwd.hasPrefix(pp.hasSuffix("/") ? pp : pp + "/")
            }
            let user = entries.first { $0["scope"]?.stringValue == "user" }
            guard let chosen = scoped ?? user, let p = path(chosen) else { continue }
            let parts = key.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            out.append((name: parts[0], market: parts.count > 1 ? parts[1] : "", path: p))
        }
        return out.sorted { ($0.name, $0.market) < ($1.name, $1.market) }.map { (name: $0.name, path: $0.path) }
    }

    static func command(from file: CatalogFile) -> SlashCommand? {
        if Frontmatter.value("user-invocable", in: file.frontmatter)?.lowercased() == "false" { return nil }
        let summary = Frontmatter.value("description", in: file.frontmatter) ?? ""
        let tag = file.tag
        let kindAndOwner = tag.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let kind = kindAndOwner[0]
        let owner = kindAndOwner.count > 1 ? kindAndOwner[1] : nil
        let source: SlashCommand.Source
        if kind.hasPrefix("plugin-"), let owner { source = .plugin(owner) }
        else if kind.hasPrefix("project-") { source = .project }
        else if kind.hasPrefix("user-") { source = .user }
        else { return nil }

        var name: String
        if kind.hasSuffix("-skills") {
            if let n = Frontmatter.value("name", in: file.frontmatter) { name = n }
            else {
                let parent = (file.path as NSString).deletingLastPathComponent
                name = (parent as NSString).lastPathComponent
            }
        } else {
            let prefix = file.root.hasSuffix("/") ? file.root : file.root + "/"
            guard file.path.hasPrefix(prefix) else { return nil }
            var rel = String(file.path.dropFirst(prefix.count))
            if rel.hasSuffix(".md") { rel = String(rel.dropLast(3)) }
            name = rel.replacingOccurrences(of: "/", with: ":")
        }
        guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { return nil }
        if case .plugin(let p) = source { name = p + ":" + name }
        return SlashCommand(name: name, summary: summary, source: source, opensDialog: false)
    }
}
