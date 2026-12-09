import Foundation
import Synchronization
@testable import Herdie
@testable import HerdieCore

/// The Mac side of the composer: serves screens in order (the last repeats) and records keys and uploads.
/// `screen` goes to `ChatDeps.screen`; `deps(catalog:)` is the `ComposerDeps` (keys, put, catalog, pause).
final class FakeMac: Sendable {
    let screens: Mutex<[String]>
    let keys = Mutex<[[String]]>([])
    let puts = Mutex<[String]>([])
    let putData = Mutex<[Data]>([])
    let screenError = Mutex<Error?>(nil)
    /// Called with the key names of each `keys` call (after it is recorded).
    let onKeys = Mutex<(@Sendable ([String]) async -> Void)?>(nil)
    /// What `terminal.get` says (`ComposerDeps.status`); tests change it to model the Mac.
    let live = Mutex(LiveStatus(state: "working", statusMs: 1))
    /// What each `terminal.keys` reports (the status it pressed into).
    let keysOutcome = Mutex(KeysOutcome())
    /// `stop` calls (the chat's Stop: `terminal.interrupt`), and what each returns.
    let stops = Mutex(0)
    let stopOutcome = Mutex("stopped")
    init(_ screens: [String] = []) { self.screens = Mutex(screens) }

    /// Stop: counts, and (when it stops) the live status goes idle with a new `status_ms`.
    var stop: @Sendable (String) async throws -> String {
        { _ in
            self.stops.withLock { $0 += 1 }
            let outcome = self.stopOutcome.withLock { $0 }
            if outcome == "stopped" { self.live.withLock { $0 = LiveStatus(state: "idle", statusMs: ($0.statusMs ?? 0) + 1) } }
            return outcome
        }
    }

    var screen: @Sendable (String) async throws -> String {
        { _ in
            if let e = self.screenError.withLock({ $0 }) { throw e }
            return self.screens.withLock { $0.count > 1 ? $0.removeFirst() : ($0.first ?? "") }
        }
    }

    func deps(catalog: SlashCatalog? = nil) -> ComposerDeps {
        ComposerDeps(
            keys: { _, k in
                self.keys.withLock { $0.append(k) }
                await self.onKeys.withLock { $0 }?(k)
                return self.keysOutcome.withLock { $0 }
            },
            put: { _, name, data in self.puts.withLock { $0.append(name) }; self.putData.withLock { $0.append(data) }; return "/Users/n/.hc/put/\(name)" },
            catalog: catalog,
            pause: { _ in },
            status: { _ in self.live.withLock { $0 } })
    }
}

let screenRule = String(repeating: "─", count: 120)
func claudeScreen(_ input: String, above: [String] = []) -> String {
    (above + ["", screenRule, "❯\u{a0}" + input, screenRule, "  status"]).joined(separator: "\n")
}
func dialogScreen() -> String { ["", " Usage", "  Total cost:  $0.42", "  Esc to cancel"].joined(separator: "\n") }

let composerT1JSON = #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#

/// Re-applies the terminal's snapshot with the given status (`idle`, `working`, `blocked`).
@MainActor func setStatus(_ store: HerdrStore, _ state: String, seq: Int = 100) {
    let json = composerT1JSON.replacingOccurrences(of: #""state":"idle""#, with: #""state":"\#(state)""#)
    store.applySnapshot(seq: UInt64(seq), terminals: [try! JSONValue(parsing: json)])
}

/// A chat model on the usual test deps (session `/r`, config dir `/c`) plus the composer deps.
@MainActor func composerModelWithTranscript(
    composer: ComposerDeps?, screen: (@Sendable (String) async throws -> String)? = nil, working: Bool = false,
    send: (@Sendable (String, String) async throws -> Void)? = nil, started: Bool? = nil,
    stop: @escaping @Sendable (String) async throws -> String = { _ in "stopped" }
) throws -> (model: ChatModel, src: MemorySource, path: String, store: HerdrStore) {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: composerT1JSON)])
    if working { setStatus(store, "working", seq: 2) }
    var deps = ChatDeps(
        locate: { _ in SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil) },
        source: src,
        // hc's `started` for every send (nil: can't tell).
        send: { t, text in try await send?(t, text); return started },
        stop: stop,
        approve: { _, _, _, _ in }
    )
    deps.screen = screen
    deps.composer = composer
    return (ChatModel(terminalID: "t1", store: store, deps: deps), src, path, store)
}

@MainActor func composerModelWithTranscript(
    mac: FakeMac, catalog: SlashCatalog? = nil, working: Bool = false,
    send: (@Sendable (String, String) async throws -> Void)? = nil, started: Bool? = nil
) throws -> (model: ChatModel, src: MemorySource, path: String, store: HerdrStore) {
    try composerModelWithTranscript(composer: mac.deps(catalog: catalog), screen: mac.screen, working: working, send: send, started: started, stop: mac.stop)
}

@MainActor func composerModelWithStore(
    mac: FakeMac, catalog: SlashCatalog? = nil, working: Bool = false,
    send: (@Sendable (String, String) async throws -> Void)? = nil, started: Bool? = nil
) throws -> (ChatModel, HerdrStore) {
    let r = try composerModelWithTranscript(composer: mac.deps(catalog: catalog), screen: mac.screen, working: working, send: send, started: started, stop: mac.stop)
    return (r.model, r.store)
}

@MainActor func composerModel(
    mac: FakeMac, catalog: SlashCatalog? = nil, working: Bool = false,
    send: (@Sendable (String, String) async throws -> Void)? = nil, started: Bool? = nil
) throws -> ChatModel {
    try composerModelWithStore(mac: mac, catalog: catalog, working: working, send: send, started: started).0
}

@MainActor func composerModel(
    composer: ComposerDeps, screen: (@Sendable (String) async throws -> String)? = nil, working: Bool = false,
    send: (@Sendable (String, String) async throws -> Void)? = nil
) throws -> ChatModel {
    try composerModelWithTranscript(composer: composer, screen: screen, working: working, send: send).model
}
