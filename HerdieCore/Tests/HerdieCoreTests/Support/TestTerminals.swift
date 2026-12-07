import Foundation
@testable import HerdieCore

enum TestTerminals {
    static func agent(
        _ address: String, _ state: String, title: String = "", msg: String? = nil,
        turn: Int64 = 5, seen: Int64 = 5, where whereLabel: String? = nil, ms: Int64 = 0
    ) -> Terminal {
        var labels: [String: JSONValue] = ["herdr.seen": .string(String(seen))]
        if let whereLabel { labels["where"] = .string(whereLabel) }
        var status: [String: JSONValue] = ["app": .string("claude-code"), "state": .string(state)]
        if let msg { status["msg"] = .string(msg) }
        let value: JSONValue = .object([
            "address": .string(address), "state": .string("live"), "turn": .int(turn), "status_ms": .int(ms),
            "title": .string(title), "labels": .object(labels), "status": .object(status),
            "foreground": .object(["pid": .int(1), "argv": .array([.string("claude")]), "name": .string("2.1"), "cwd": .string("/")]),
        ])
        return try! value.decode(Terminal.self)
    }

    static func shell(_ address: String, where whereLabel: String? = nil) -> Terminal {
        var labels: [String: JSONValue] = [:]
        if let whereLabel { labels["where"] = .string(whereLabel) }
        let value: JSONValue = .object([
            "address": .string(address), "state": .string("live"), "argv": .array([.string("/bin/zsh"), .string("-l")]),
            "labels": .object(labels),
            "foreground": .object(["pid": .int(2), "argv": .array([.string("-zsh")]), "name": .string("zsh"), "cwd": .string("/")]),
        ])
        return try! value.decode(Terminal.self)
    }

    static func layout() throws -> HerdrLayout { try HerdrLayout(doc: Fixture.json("layout-two-spaces.json")) }
}
