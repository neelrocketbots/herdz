import Foundation
@testable import HerdieCore

/// Each openChannel() returns a FakeChannel answering a tiny fake hc.
final class FakeOpener: HCChannelOpener, @unchecked Sendable {
    let version: String
    let terminals: [JSONValue]
    private let lock = NSLock()
    private(set) var channels: [FakeChannel] = []
    private var _shutdowns = 0
    private var _silent: Set<String> = []
    private var _failing: Set<String> = []
    private var _holdShutdown = false
    private var _hangClose = false
    private var _listed: [JSONValue]?
    private var _listCalls = 0
    /// Called for each `terminal.list` with its 1-based call number; the reply is held until `reply()` is called.
    /// With no hook the reply is immediate.
    var listHook: (@Sendable (_ call: Int, _ reply: @escaping @Sendable () -> Void) -> Void)? {
        get { lock.withLock { _listHook } }
        set { lock.withLock { _listHook = newValue } }
    }
    private var _listHook: (@Sendable (Int, @escaping @Sendable () -> Void) -> Void)?
    var listCalls: Int { lock.withLock { _listCalls } }
    /// What `terminal.list` answers; the subscribe terminals when nil.
    var listed: [JSONValue]? {
        get { lock.withLock { _listed } }
        set { lock.withLock { _listed = newValue } }
    }
    /// Methods the fake hc answers with an error.
    var failing: Set<String> {
        get { lock.withLock { _failing } }
        set { lock.withLock { _failing = newValue } }
    }
    /// Methods the fake hc never answers (to simulate a stalled or half-open link).
    var silent: Set<String> {
        get { lock.withLock { _silent } }
        set { lock.withLock { _silent = newValue } }
    }
    /// While true, shutdown() blocks (after counting itself), keeping the caller suspended.
    var holdShutdown: Bool {
        get { lock.withLock { _holdShutdown } }
        set { lock.withLock { _holdShutdown = newValue } }
    }
    /// While true, channels opened from now on (and those already open) hang in close().
    var hangClose: Bool {
        get { lock.withLock { _hangClose } }
        set {
            let all = lock.withLock { _hangClose = newValue; return channels }
            for ch in all { ch.hangOnClose = newValue }
        }
    }
    var openCount: Int { lock.withLock { channels.count } }
    var shutdownCount: Int { lock.withLock { _shutdowns } }
    var allChannels: [FakeChannel] { lock.withLock { channels } }

    init(version: String = "0.1.23", terminals: [JSONValue]) {
        self.version = version
        self.terminals = terminals
    }

    func openChannel() async throws -> any HCChannel {
        let version = version, terminals = terminals
        let box = ChannelBox()
        let ch = FakeChannel { [weak self, box] req in
            if let method = req["method"]?.stringValue, self?.silent.contains(method) == true { return nil }
            if let method = req["method"]?.stringValue, self?.failing.contains(method) == true { return replyError(req, kind: "unavailable") }
            switch req["method"]?.stringValue {
            case "hello": return reply(req, .object(["version": .string(version), "generation": .int(1), "methods": .array([])]))
            case "events.subscribe":
                let docsOnly = req["params"]?["docs"] != nil
                return reply(req, .object(["seq": .int(10), "terminals": .array(docsOnly ? [] : terminals)]))
            case "doc.get": return reply(req, .object(["value": .null, "version": .int(0)]))
            case "machine.exec": return reply(req, .object(["code": .int(0), "stdout": .string(""), "stderr": .string(""), "timed_out": .bool(false)]))
            case "terminal.list":
                let line = reply(req, .object(["terminals": .array(self?.listed ?? terminals), "hidden_finished": .int(0), "machines": .array([])]))
                guard let self else { return line }
                let (n, hook) = self.lock.withLock { self._listCalls += 1; return (self._listCalls, self._listHook) }
                guard let hook else { return line }
                hook(n) { box.channel?.receive(line) }
                return nil
            default: return replyError(req, kind: "not_found")
            }
        }
        box.channel = ch
        lock.withLock {
            ch.hangOnClose = _hangClose
            channels.append(ch)
        }
        return ch
    }

    func shutdown() async {
        lock.withLock { _shutdowns += 1 }
        while holdShutdown { try? await Task.sleep(for: .milliseconds(1)) }
    }

    /// Channel order per session: 0 requests, 1 events, 2 doc.
    func channel(_ i: Int) -> FakeChannel { lock.withLock { channels[i] } }

    func waitForOpens(_ n: Int) async throws {
        for _ in 0..<2000 where openCount < n { try await Task.sleep(for: .milliseconds(1)) }
        if openCount < n { throw HCError.malformed("only \(openCount) opens") }
    }
}

@MainActor
func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(1)) }
    if !condition() { throw HCError.malformed("condition not met") }
}

private final class ChannelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _channel: FakeChannel?
    var channel: FakeChannel? {
        get { lock.withLock { _channel } }
        set { lock.withLock { _channel = newValue } }
    }
}
