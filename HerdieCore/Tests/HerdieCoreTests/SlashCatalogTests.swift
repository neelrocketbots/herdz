import Foundation
import Synchronization
import Testing
@testable import HerdieCore

@Test func frontmatterReadsPlainQuotedAndFoldedValues() {
    #expect(Frontmatter.value("description", in: ["description: Say hello"]) == "Say hello")
    #expect(Frontmatter.value("description", in: [#"description: "Top level, quoted""#]) == "Top level, quoted")
    #expect(Frontmatter.value("description", in: ["description: >", "  first line", "  second line", "name: x"]) == "first line second line")
    #expect(Frontmatter.value("description", in: ["name: x"]) == nil)
    let long = String(repeating: "a", count: 300)
    #expect(Frontmatter.value("description", in: ["description: \(long)"])?.count == Frontmatter.summaryLimit)
}

@Test func scriptQuotesEveryPathAndListsSkillsByFileName() {
    let s = SlashCatalog.listScript([
        .init(tag: "user-commands", dir: "/Users/n/.claude3/commands", kind: .commands),
        .init(tag: "project-skills", dir: "/r/it's here/.claude/skills", kind: .skills),
        .init(tag: "installed", dir: "/Users/n/.claude3/plugins/installed_plugins.json", kind: .json),
    ])
    #expect(s.contains(ShellQuote.single("/r/it's here/.claude/skills")))
    #expect(s.contains("SKILL.md"))
    #expect(s.contains("'*.md'"))
}

@Test func outputParsesFilesAndJSON() {
    let out = "\u{1e}md\u{1f}project-commands\u{1f}/r/.claude/commands\u{1f}/r/.claude/commands/ns/hello.md\ndescription: Say hello\n"
        + "\u{1e}json\u{1f}settings\n{\"enabledPlugins\":{\"sp@m\":true}}\n"
    let (files, json) = SlashCatalog.parseOutput(out)
    #expect(files == [CatalogFile(tag: "project-commands", root: "/r/.claude/commands", path: "/r/.claude/commands/ns/hello.md", frontmatter: ["description: Say hello"])])
    #expect(json["settings"]?["enabledPlugins"]?["sp@m"] == .bool(true))
}

@Test func commandNamesFollowFolderAndSource() {
    func file(_ tag: String, _ root: String, _ path: String, _ fm: [String] = []) -> CatalogFile {
        CatalogFile(tag: tag, root: root, path: path, frontmatter: fm)
    }
    let ns = SlashCatalog.command(from: file("project-commands", "/r/c", "/r/c/ns/hello.md", ["description: Hi"]))
    #expect(ns?.name == "ns:hello")
    #expect(ns?.source == .project)
    #expect(SlashCatalog.command(from: file("user-skills", "/u/s", "/u/s/tidy/SKILL.md", ["name: tidy-up"]))?.name == "tidy-up")
    #expect(SlashCatalog.command(from: file("user-skills", "/u/s", "/u/s/tidy/SKILL.md"))?.name == "tidy")
    let plug = SlashCatalog.command(from: file("plugin-skills:superpowers", "/p/skills", "/p/skills/brainstorming/SKILL.md", ["name: brainstorming"]))
    #expect(plug?.name == "superpowers:brainstorming")
    #expect(plug?.source == .plugin("superpowers"))
    #expect(SlashCatalog.command(from: file("user-skills", "/u/s", "/u/s/x/SKILL.md", ["user-invocable: false"])) == nil)
}

@Test func enabledPluginsPickTheRightInstall() throws {
    let installed = try JSONValue(parsing: #"""
    {"version":2,"plugins":{
      "sp@m":[{"scope":"project","projectPath":"/other","installPath":"/old"},{"scope":"user","installPath":"/new"}],
      "off@m":[{"scope":"user","installPath":"/off"}],
      "proj@m":[{"scope":"project","projectPath":"/r","installPath":"/proj"}]}}
    """#)
    let user = try JSONValue(parsing: #"{"enabledPlugins":{"sp@m":true,"off@m":true,"proj@m":true}}"#)
    let local = try JSONValue(parsing: #"{"enabledPlugins":{"off@m":false}}"#)
    let picked = SlashCatalog.enabledPlugins(installed: installed, settings: [user, nil, local], cwd: "/r/sub")
    #expect(picked.map(\.name) == ["proj", "sp"])
    #expect(picked.map(\.path) == ["/proj", "/new"])
}

/// Serves phase A and phase B by what the line asks for, counting calls.
private final class CatalogRunner: CommandRunner, Sendable {
    let calls = Mutex(0)
    let fail = Mutex(false)
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        calls.withLock { $0 += 1 }
        if fail.withLock({ $0 }) { throw ActionError.offline }
        if line.contains("plugin-skills:sp") {
            return ExecResult(code: 0, stdout: Data("\u{1e}md\u{1f}plugin-skills:sp\u{1f}/new/skills\u{1f}/new/skills/brainstorming/SKILL.md\nname: brainstorming\ndescription: Ideas first\n".utf8))
        }
        let a = "\u{1e}md\u{1f}project-commands\u{1f}/r/.claude/commands\u{1f}/r/.claude/commands/top.md\ndescription: Top\n"
            + "\u{1e}json\u{1f}installed\n{\"plugins\":{\"sp@m\":[{\"scope\":\"user\",\"installPath\":\"/new\"}]}}\n"
            + "\u{1e}json\u{1f}settings\n{\"enabledPlugins\":{\"sp@m\":true}}\n"
        return ExecResult(code: 0, stdout: Data(a.utf8))
    }
}

@Test func loadMergesBuiltinsCustomAndPluginsAndCaches() async {
    let runner = CatalogRunner()
    let catalog = SlashCatalog(runner: runner)
    #expect(await catalog.cached(configDir: "/c", cwd: "/r") == nil)
    let all = await catalog.load(configDir: "/c", cwd: "/r")
    #expect(all.contains { $0.name == "top" && $0.source == .project })
    #expect(all.contains { $0.name == "sp:brainstorming" && $0.summary == "Ideas first" })
    #expect(all.contains { $0.name == "cost" && $0.source == .builtin })
    #expect(runner.calls.withLock { $0 } == 2)
    _ = await catalog.load(configDir: "/c", cwd: "/r")              // fresh: no new calls
    #expect(runner.calls.withLock { $0 } == 2)
    #expect(await catalog.cached(configDir: "/c", cwd: "/r") == all)
}

@Test func failedReloadKeepsTheLastGoodList() async {
    let runner = CatalogRunner()
    let clock = Mutex(ContinuousClock.now)
    let catalog = SlashCatalog(runner: runner, now: { clock.withLock { $0 } })
    let good = await catalog.load(configDir: "/c", cwd: "/r")
    clock.withLock { $0 = $0.advanced(by: .seconds(301)) }
    runner.fail.withLock { $0 = true }
    #expect(await catalog.load(configDir: "/c", cwd: "/r") == good)
}

/// A dead link doesn't run `machine.exec` on every "/": a failure waits out the TTL like a success.
@Test func failedLoadIsNotRetriedUntilTheTTLPasses() async {
    let runner = CatalogRunner()
    runner.fail.withLock { $0 = true }
    let clock = Mutex(ContinuousClock.now)
    let catalog = SlashCatalog(runner: runner, now: { clock.withLock { $0 } })
    #expect(await catalog.load(configDir: "/c", cwd: "/r") == BuiltinCommands.all)
    #expect(await catalog.load(configDir: "/c", cwd: "/r") == BuiltinCommands.all)
    #expect(runner.calls.withLock { $0 } == 1)
    clock.withLock { $0 = $0.advanced(by: .seconds(301)) }
    runner.fail.withLock { $0 = false }
    #expect(await catalog.load(configDir: "/c", cwd: "/r").contains { $0.name == "top" })
    #expect(runner.calls.withLock { $0 } == 3)
}

@Test func offlineFirstLoadStillHasBuiltins() async {
    let runner = CatalogRunner()
    runner.fail.withLock { $0 = true }
    let all = await SlashCatalog(runner: runner).load(configDir: "/c", cwd: "/r")
    #expect(all == BuiltinCommands.all)
}

@Test func frontmatterBlockKeepsParagraphsUntilIndentationEnds() {
    let fm = ["description: >", "  first", "", "  second", "name: x"]
    #expect(Frontmatter.value("description", in: fm) == "first second")
}

@Test func namesWithSpacesAreSkippedAndPluginTiesAreStable() throws {
    let spaced = CatalogFile(tag: "user-commands", root: "/u/c", path: "/u/c/my cmd.md", frontmatter: [])
    #expect(SlashCatalog.command(from: spaced) == nil)
    let installed = try JSONValue(parsing: #"{"plugins":{"p@b":[{"scope":"user","installPath":"/b"}],"p@a":[{"scope":"user","installPath":"/a"}]}}"#)
    let settings = try JSONValue(parsing: #"{"enabledPlugins":{"p@b":true,"p@a":true}}"#)
    #expect(SlashCatalog.enabledPlugins(installed: installed, settings: [settings], cwd: "/r").map(\.path) == ["/a", "/b"])
}

@Test func emptyCwdAndConfigDirReadNothing() async {
    let runner = CatalogRunner()
    let all = await SlashCatalog(runner: runner).load(configDir: "", cwd: "")
    #expect(all == BuiltinCommands.all)
    #expect(runner.calls.withLock { $0 } == 0)
}

@Test func listScriptRunsUnderShWithAQuoteInThePath() throws {
    let base = URL(fileURLWithPath: "/Users/neel/Dev/herdie/.worktrees/_bench/plan3d")
    let root = base.appendingPathComponent("it's-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let cmds = root.appendingPathComponent("commands/ns")
    try FileManager.default.createDirectory(at: cmds, withIntermediateDirectories: true)
    try "---\ndescription: Say hello\n---\nbody\n".write(to: cmds.appendingPathComponent("hello.md"), atomically: true, encoding: .utf8)
    try "x".write(to: root.appendingPathComponent("commands/bad\u{1}name.md"), atomically: true, encoding: .utf8)
    let script = SlashCatalog.listScript([.init(tag: "user-commands", dir: root.appendingPathComponent("commands").path, kind: .commands)])
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", script]
    let pipe = Pipe()
    p.standardOutput = pipe
    try p.run()
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let (files, _) = SlashCatalog.parseOutput(String(decoding: out, as: UTF8.self))
    #expect(files.count == 1)
    #expect(files.first?.frontmatter == ["description: Say hello"])
    #expect(files.flatMap { SlashCatalog.command(from: $0) }.map(\.name) == ["ns:hello"])
}
