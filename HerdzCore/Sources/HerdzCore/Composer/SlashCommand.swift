import Foundation

/// One entry of the composer's slash list.
public struct SlashCommand: Equatable, Sendable, Identifiable {
    public enum Source: Equatable, Sendable { case builtin, project, user, plugin(String) }
    /// Without the slash: "cost", "ns:hello", "superpowers:brainstorming".
    public var name: String
    /// One line; may be empty.
    public var summary: String
    public var source: Source
    /// Opens a dialog on the Mac and writes nothing to the transcript.
    public var opensDialog: Bool
    public init(name: String, summary: String, source: Source, opensDialog: Bool) {
        self.name = name; self.summary = summary; self.source = source; self.opensDialog = opensDialog
    }
    public var id: String { name }
    public var invocation: String { "/" + name + " " }
}

/// Claude Code 2.1.x built-ins worth offering on a phone. `opensDialog` is true only for the commands Task 0 measured to open a dialog; the post-send check catches the rest.
public enum BuiltinCommands {
    private static func b(_ name: String, _ summary: String, dialog: Bool = false) -> SlashCommand {
        SlashCommand(name: name, summary: summary, source: .builtin, opensDialog: dialog)
    }
    public static let all: [SlashCommand] = [
        b("add-dir", "Add a working directory"),
        b("agents", "Manage subagents"),
        b("clear", "Clear the conversation"),
        b("compact", "Summarise and compact the conversation"),
        b("config", "Settings", dialog: true),
        b("context", "Context usage"),
        b("cost", "Cost and usage", dialog: true),
        b("doctor", "Check the install"),
        b("export", "Export the conversation"),
        b("help", "Help", dialog: true),
        b("hooks", "Manage hooks"),
        b("init", "Write a CLAUDE.md for this project"),
        b("mcp", "MCP servers"),
        b("memory", "Edit memory files"),
        b("model", "Choose the model", dialog: true),
        b("permissions", "Tool permissions", dialog: true),
        b("plugin", "Plugins"),
        b("pr-comments", "Fetch pull request comments"),
        b("release-notes", "Release notes"),
        b("resume", "Resume a conversation", dialog: true),
        b("review", "Review a pull request"),
        b("rewind", "Rewind the conversation"),
        b("security-review", "Security review of pending changes"),
        b("status", "Version, model and account", dialog: true),
        b("todos", "Current todos"),
        b("usage", "Plan usage limits", dialog: true),
    ]
}

public enum SlashFilter {
    /// The text after `/` while the draft is a bare command being typed: one line, no space yet. Lowercased.
    public static func query(draft: String) -> String? {
        guard draft.hasPrefix("/"), !draft.contains(where: { $0 == " " || $0 == "\n" }) else { return nil }
        return String(draft.dropFirst()).lowercased()
    }

    public static func matches(_ query: String, in commands: [SlashCommand], limit: Int = 50) -> [SlashCommand] {
        let ranked: [(Int, SlashCommand)] = commands.compactMap { c in
            let n = c.name.lowercased()
            if query.isEmpty { return (sourceRank(c.source), c) }
            if n.hasPrefix(query) { return (0, c) }
            if n.split(whereSeparator: { $0 == ":" || $0 == "-" || $0 == "_" }).contains(where: { $0.hasPrefix(query) }) { return (1, c) }
            if n.contains(query) { return (2, c) }
            if query.count >= 2, c.summary.lowercased().contains(query) { return (3, c) }
            return nil
        }
        return ranked.sorted {
            $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.name.count != $1.1.name.count && !query.isEmpty ? $0.1.name.count < $1.1.name.count : $0.1.name < $1.1.name
        }.prefix(limit).map(\.1)
    }

    static func sourceRank(_ s: SlashCommand.Source) -> Int {
        switch s { case .project: 0; case .user: 1; case .plugin: 2; case .builtin: 3 }
    }
}

/// How the composer's keyboard treats a draft.
public enum DraftInput {
    /// A `!` shell command or a `/` command: typed literally, so no autocorrect and no capital letters.
    public static func isLiteral(_ draft: String) -> Bool {
        draft.hasPrefix("!") || draft.hasPrefix("/")
    }
}

public enum DialogTitle {
    /// "/cost" from a sent "/cost" or "/model opus": the command a dialog opened for names its sheet and chip.
    /// Nil for anything that isn't a slash command.
    public static func command(sent: String) -> String? {
        let text = sent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("/"), let word = text.split(whereSeparator: { $0 == " " || $0 == "\n" }).first, word.count > 1 else { return nil }
        return String(word)
    }
}
