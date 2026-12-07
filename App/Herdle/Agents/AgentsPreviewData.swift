#if DEBUG
import SwiftUI
import HerdleCore

@MainActor
enum AgentsPreviewData {
    static func model() -> AppModel {
        let m = AppModel(configs: MacConfigStore(defaults: UserDefaults(suiteName: "preview")!))
        func agent(_ a: String, _ where_: String, _ state: String, _ msg: String, _ ms: Int64) -> JSONValue {
            .object([
                "address": .string(a), "state": .string("live"), "turn": .int(3), "status_ms": .int(ms),
                "labels": .object(["where": .string(where_)]),
                "status": .object(["app": .string("claude-code"), "state": .string(state), "msg": .string(msg)]),
            ])
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        m.store.applySnapshot(seq: 1, terminals: [
            agent("t1", "acme-web / 1", "blocked", "Wants to edit ReplyBox.vue", now - 60_000),
            agent("t2", "upglance / 1", "working", "Running tests · 41 passed so far", now - 240_000),
            agent("t3", "voice-routing / 1", "done", "Opened PR #4512 · CI passing", now - 1_200_000),
        ])
        return m
    }
}

#Preview { AgentsView().environment(AgentsPreviewData.model()).preferredColorScheme(.dark) }
#endif
