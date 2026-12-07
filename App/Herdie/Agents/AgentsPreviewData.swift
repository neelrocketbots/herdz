#if DEBUG
import SwiftUI
import HerdieCore
import HerdieSSH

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
        // `-herdiePreviewFailure hostKeyChanged|authRefused|hcTooOld`: the failure card for that error.
        let oldKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        let newKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHo2VZbXz0fjCgr3hMrO5rI9kfM7Hcf9GQ4m1bUQWqQ7"
        switch UserDefaults.standard.string(forKey: "herdiePreviewFailure") {
        case "hostKeyChanged":
            let mac = m.macConfig(for: SSHTarget(host: "neels-mac", username: "neel"))
            m.noteHostKey(macID: mac.id, seen: oldKey)
            m.noteHostKey(macID: mac.id, seen: newKey)
            m.previewConnectionState = .failed(.hostKeyChanged(expected: HostKeyFingerprint.sha256(openSSH: oldKey),
                                                                received: HostKeyFingerprint.sha256(openSSH: newKey)))
        case "authRefused": m.previewConnectionState = .failed(.authRefused)
        case "hcTooOld": m.previewConnectionState = .failed(.hcTooOld("0.1.2"))
        default: break
        }
        return m
    }
}

#Preview { AgentsView().environment(AgentsPreviewData.model()).preferredColorScheme(.dark) }
#endif
