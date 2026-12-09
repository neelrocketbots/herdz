import Foundation

/// The model and the context it filled, from the latest assistant record that carries `message.usage`.
public struct ModelUsage: Equatable, Sendable, Codable {
    /// `message.model`, e.g. `claude-opus-5-5`.
    public var model: String
    /// `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`: what the model saw.
    public var contextTokens: Int

    public init(model: String, contextTokens: Int) {
        self.model = model; self.contextTokens = contextTokens
    }

    /// One JSONL line → usage, or nil when it isn't an assistant record with a real model and non-zero usage.
    public static func parse(line: String) -> ModelUsage? {
        guard line.contains(#""usage""#), let record = try? JSONValue(parsing: line),
              record["type"]?.stringValue == "assistant",
              let message = record["message"], let model = message["model"]?.stringValue,
              !model.isEmpty, !model.hasPrefix("<"),      // "<synthetic>": Claude Code's own error replies
              let usage = message["usage"] else { return nil }
        let keys = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
        let total = keys.reduce(0) { $0 + Int(usage[$1]?.int64Value ?? 0) }
        guard total > 0 else { return nil }
        return ModelUsage(model: model, contextTokens: total)
    }

    /// The last usable line in a chunk of JSONL text (a `file.read` result), scanning from the end.
    /// Only lines that mention both `"assistant"` and `"usage"` are parsed.
    public static func latest(in text: String) -> ModelUsage? {
        for line in text.split(separator: "\n").reversed() where line.contains(#""assistant""#) {
            if let usage = parse(line: String(line)) { return usage }
        }
        return nil
    }
}

/// Context window sizes and short names for Claude model ids. The only place they live.
public enum ModelContext {
    public static let standardWindow = 200_000
    public static let longWindow = 1_000_000

    /// Model id prefixes with a 1M-token window (Claude models table, 2026-11). Others get 200K.
    static let longPrefixes = [
        "claude-fable-", "claude-mythos-",
        "claude-opus-5", "claude-sonnet-5", "claude-haiku-5",
        "claude-opus-4-6", "claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-4-6",
    ]

    /// The window for `model`. A `[1m]` suffix means 1M. Else the account's window from `windows` (see
    /// `windows(configJSON:)`), else the table; more tokens used than either allows means 1M.
    public static func window(for model: String, used: Int = 0, windows: [String: Int] = [:]) -> Int {
        let id = model.lowercased()
        if id.hasSuffix("[1m]") { return longWindow }
        if let w = windows[id], w > 0 { return used > w ? longWindow : w }
        if longPrefixes.contains(where: id.hasPrefix) { return longWindow }
        return used > standardWindow ? longWindow : standardWindow
    }

    /// Claude Code's own per-model windows for this account, cached in the config's `.claude.json` (a
    /// subscription gets Opus 5.5 at 400K where the API gives 1M). Its statusline's `ctx %` uses these, so the
    /// phone must too. Empty when the file has none (an API key or gateway account: the table applies).
    public static func windows(configJSON text: String) -> [String: Int] {
        guard text.contains(windowsFlag), let root = try? JSONValue(parsing: text) else { return [:] }
        for cache in ["cachedGrowthBookFeatures", "cachedFeatureFlags"] {
            guard case .object(let map)? = root[cache]?[windowsFlag]?["windows"] else { continue }
            var out: [String: Int] = [:]
            for (model, value) in map { if let n = value.int64Value, n > 0 { out[model.lowercased()] = Int(n) } }
            if !out.isEmpty { return out }
        }
        return [:]
    }

    static let windowsFlag = "tengu_glimmering_blanket"

    /// The config's `.claude.json`: `~/.claude.json` for the default `~/.claude`, else inside the config dir.
    public static func configFile(configDir: String, home: String) -> String {
        let dir = configDir.hasSuffix("/") ? String(configDir.dropLast()) : configDir
        return dir == home + "/.claude" ? home + "/.claude.json" : dir + "/.claude.json"
    }

    /// `claude-opus-5-5` → "Opus 5.5", `claude-sonnet-4-5-20250929` → "Sonnet 4.5", `claude-fable-5` → "Fable 5".
    /// Ids that don't look like `claude-<family>-<n>…` come back unchanged.
    public static func displayName(_ model: String) -> String {
        var id = model
        if id.hasSuffix("[1m]") { id.removeLast(4) }
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", let family = parts[1].first, family.isLetter else { return model }
        // Version parts are short numbers; a date (8 digits) ends them.
        let version = parts.dropFirst(2).prefix { $0.count <= 2 && Int($0) != nil }
        guard !version.isEmpty else { return model }
        return parts[1].prefix(1).uppercased() + parts[1].dropFirst() + " " + version.joined(separator: ".")
    }
}

/// What the status strip shows for model and context.
public struct ContextMeter: Equatable, Sendable {
    public var modelName: String
    public var usedTokens: Int
    public var windowTokens: Int
    /// 0…100, rounded like Claude Code's statusline `used_percentage`; 100 when the window is full or overfull.
    public var percent: Int

    /// `windows`: the account's own windows (`ModelContext.windows(configJSON:)`).
    public init(_ usage: ModelUsage, windows: [String: Int] = [:]) {
        modelName = ModelContext.displayName(usage.model)
        usedTokens = usage.contextTokens
        windowTokens = ModelContext.window(for: usage.model, used: usage.contextTokens, windows: windows)
        percent = min(100, Int((Double(usage.contextTokens) * 100 / Double(windowTokens)).rounded()))
    }

    /// "12K" / "1.2M" style token counts for the strip.
    public static func short(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_000_000
            return m.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if tokens >= 1_000 { return "\(tokens / 1_000)K" }
        return "\(tokens)"
    }
}
