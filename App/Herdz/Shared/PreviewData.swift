#if DEBUG
import Foundation
import HerdzCore
import HerdzSSH

/// A fixture Mac for the DEBUG preview launch arguments and #Previews: six spaces; agents blocked (t1),
/// working (t3), done-unseen (t5) and four idle (t7–t10); three shells (t2, t4, t6) and one that exited (t11), with canned screens.
@MainActor
enum PreviewData {
    static let layoutJSON = #"""
    {"spaces":[
     {"id":"spWeb","name":"","folder":"/Users/me/Dev/acme-web","tabs":[
       {"id":"tbWeb1","name":"","root":{"id":"tbWeb1","type":"row","children":[
         {"id":"sWeb","type":"column","size":{"weight":1.0},"children":[
           {"id":"p1","type":"block","size":{"weight":1.5},"content":{"terminal":"t1"}},
           {"id":"p2","type":"block","size":{"weight":0.5},"content":{"terminal":"t2"}}]}]}},
       {"id":"tbWeb2","name":"review","root":{"id":"tbWeb2","type":"row","children":[
         {"id":"p5","type":"block","content":{"terminal":"t5"}}]}}]},
     {"id":"spUp","name":"","folder":"/Users/me/Dev/upglance","tabs":[
       {"id":"tbUp1","name":"","root":{"id":"tbUp1","type":"row","children":[
         {"id":"p3","type":"block","size":{"weight":2.0},"content":{"terminal":"t3"}},
         {"id":"sUp","type":"column","size":{"weight":1.0},"children":[
           {"id":"p4","type":"block","content":{"terminal":"t4"}},
           {"id":"p6","type":"block","content":{"terminal":"t6"}},
           {"id":"p11","type":"block","content":{"terminal":"t11"}}]}]}}]},
     {"id":"spHiccup","name":"","folder":"/Users/me/Dev/hiccup","tabs":[
       {"id":"tbH","name":"","root":{"id":"tbH","type":"row","children":[{"id":"p7","type":"block","content":{"terminal":"t7"}}]}}]},
     {"id":"spNotch","name":"","folder":"/Users/me/Dev/notchkit","tabs":[
       {"id":"tbN","name":"","root":{"id":"tbN","type":"row","children":[{"id":"p8","type":"block","content":{"terminal":"t8"}}]}}]},
     {"id":"spHelm","name":"","folder":"/Users/me/Dev/toolbox","tabs":[
       {"id":"tbHe","name":"","root":{"id":"tbHe","type":"row","children":[{"id":"p9","type":"block","content":{"terminal":"t9"}}]}}]},
     {"id":"spMods","name":"","folder":"/Users/me/Dev/herdr-mods","tabs":[
       {"id":"tbM","name":"","root":{"id":"tbM","type":"row","children":[{"id":"p10","type":"block","content":{"terminal":"t10"}}]}}]}
    ]}
    """#

    static let screens: [String: String] = [
        "t1": "  Wants to edit src/ReplyBox.vue\n\n  1. Yes\n  2. Yes, allow all edits this session\n  3. No\n",
        "t2": "\u{1B}[32m  VITE v6.0.1\u{1B}[0m  ready in 412 ms\n\n  ➜  Local:   \u{1B}[36mhttp://localhost:5173/\u{1B}[0m\n  ➜  Network: use --host to expose\n\n\u{1B}[2m12:01:33\u{1B}[0m [vite] hmr update /src/ReplyBox.vue\n",
        "t3": "⏺ Running the sync suite\n  ⎿  41 passed, 0 failed\n\n✻ Thinking…\n",
        "t4": " ✓ src/sync.test.ts (41)\n\n Test Files  1 passed (1)\n      Tests  41 passed (41)\n   Duration  1.80s\n\n PASS  Waiting for file changes...\n",
        "t11": "me@mac upglance % make lint\nsrc/sync.ts:12: unused import\nmake: *** [lint] Error 1\n",
        "t6": "me@mac upglance % git status\nOn branch main\nYour branch is ahead of 'origin/main' by 2 commits.\n\nnothing to commit, working tree clean\nme@mac upglance % \n",
    ]

    static func model() -> AppModel {
        let defaults = UserDefaults(suiteName: "preview")!
        defaults.removePersistentDomain(forName: "preview")
        let m = AppModel(configs: MacConfigStore(defaults: defaults))
        m.configs.add(MacConfig(id: UUID(), name: "my-macbook-pro", target: SSHTarget(host: "my-macbook-pro", username: "me"), pinnedHostKey: nil))
        m.store.applySnapshot(seq: 1, terminals: terminals())
        m.store.setLayout((try? HerdrLayout(doc: JSONValue(parsing: layoutJSON))) ?? .empty)
        let canned = screens
        var deps = TerminalDeps.noop
        deps.screen = { id, _ in canned[id] ?? "" }
        // The fixture's own statuses, so the Terminal screen's checks see what the store shows.
        let live = Dictionary(uniqueKeysWithValues: terminals().compactMap { t in t["address"]?.stringValue.map { ($0, LiveStatus(terminal: t)) } })
        deps.status = { id in live[id] ?? LiveStatus(state: nil, statusMs: nil) }
        m.terminalDepsOverride = deps
        return m
    }

    private static func terminals() -> [JSONValue] {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func agent(_ a: String, _ state: String, title: String, msg: String, turn: Int64 = 3, seen: Int64 = 3, where w: String, ago: Int64) -> JSONValue {
            .object([
                "address": .string(a), "state": .string("live"), "turn": .int(turn), "title": .string(title),
                "status_ms": .int(now - ago * 1000), "argv": .array([.string("/bin/zsh"), .string("-l")]), "cwd": .string("/Users/me/Dev"),
                "labels": .object(["herdr.seen": .string(String(seen)), "where": .string(w)]),
                "status": .object(["app": .string("claude-code"), "state": .string(state), "msg": .string(msg)]),
                "foreground": .object(["pid": .int(100), "argv": .array([.string("claude")]), "name": .string("2.1.337"), "cwd": .string("/Users/me/Dev")]),
            ])
        }
        func shell(_ a: String, _ argv: [String], where w: String) -> JSONValue {
            .object([
                "address": .string(a), "state": .string("live"), "turn": .int(0), "title": .string(""),
                "argv": .array([.string("/bin/zsh"), .string("-l")]), "cwd": .string("/Users/me/Dev"),
                "labels": .object(["where": .string(w)]),
                "foreground": .object(["pid": .int(200), "argv": .array(argv.map(JSONValue.string)), "name": .string("zsh"), "cwd": .string("/Users/me/Dev")]),
            ])
        }
        let exited: JSONValue = .object([
            "address": .string("t11"), "state": .string("finished"), "turn": .int(0), "title": .string(""),
            "argv": .array([.string("make"), .string("lint")]), "cwd": .string("/Users/me/Dev"), "exit_code": .int(2),
            "labels": .object(["where": .string("upglance / 1")]),
        ])
        return [
            agent("t1", "blocked", title: "Reply box polish", msg: "Wants to edit ReplyBox.vue", where: "acme-web / 1", ago: 60),
            shell("t2", ["npm", "run", "dev"], where: "acme-web / 1"),
            agent("t3", "working", title: "Flaky sync test", msg: "Running tests · 41 passed so far", where: "upglance / 1", ago: 240),
            shell("t4", ["vitest", "--watch"], where: "upglance / 1"),
            agent("t5", "done", title: "README install section", msg: "Rewrote the README", turn: 4, seen: 3, where: "acme-web / review", ago: 1_200),
            shell("t6", ["-zsh"], where: "upglance / 1"),
            agent("t7", "done", title: "Fixed the flaky sync test", msg: "Done", where: "hiccup / 1", ago: 3_600),
            agent("t8", "idle", title: "", msg: "Waiting for your next message", where: "notchkit / 1", ago: 7_200),
            agent("t9", "idle", title: "Logs cleanup", msg: "Waiting", where: "toolbox / 1", ago: 9_000),
            agent("t10", "idle", title: "API key alias", msg: "Waiting", where: "herdr-mods / 1", ago: 86_400),
            exited,
        ]
    }
}
#endif
