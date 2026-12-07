import Testing
@testable import HerdieCore

@Test func callGetsMatchingReply() async throws {
    let ch = FakeChannel { req in reply(req, .object(["version": .string("0.1.23")])) }
    let client = HCClient(channel: ch)
    await client.start()
    let r = try await client.call("hello")
    #expect(r["version"]?.stringValue == "0.1.23")
    #expect(ch.sent.first?.contains(#""method":"hello""#) == true)
}

@Test func concurrentCallsMatchByID() async throws {
    let ch = FakeChannel()
    let client = HCClient(channel: ch)
    await client.start()
    async let a = client.call("a")
    async let b = client.call("b")
    try await ch.waitForSent(count: 2)
    // Answer in reverse order.
    let reqs = try ch.sent.map { try JSONValue(parsing: $0) }
    for req in reqs.reversed() { ch.receive(reply(req, .string(req["method"]!.stringValue!))) }
    #expect(try await a == .string("a"))
    #expect(try await b == .string("b"))
}

@Test func rpcErrorThrowsWithKind() async throws {
    let ch = FakeChannel { req in replyError(req, kind: "not_found") }
    let client = HCClient(channel: ch)
    await client.start()
    await #expect(throws: HCError.rpc(code: -32000, message: "not_found", kind: "not_found", hint: nil)) {
        try await client.call("file.read", ["path": .string("/nope")])
    }
}

@Test func notificationsAreStreamed() async throws {
    let ch = FakeChannel()
    let client = HCClient(channel: ch)
    await client.start()
    ch.receive(#"{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":7}}"#)
    var it = client.notifications.makeAsyncIterator()
    let n = await it.next()
    #expect(n == RPCNotification(method: "heartbeat", params: .object(["seq": .int(7)])))
}

// Review Focus 1: channel drops mid-request → pending call fails, never hangs.
@Test(.timeLimit(.minutes(1))) func channelDropFailsPendingCalls() async throws {
    let ch = FakeChannel()
    let client = HCClient(channel: ch)
    await client.start()
    let pending = Task { try await client.call("terminal.list") }
    try await ch.waitForSent(count: 1)
    ch.end(throwing: HCError.exited(code: 255, stderr: "Connection reset"))
    await #expect(throws: HCError.self) { try await pending.value }
    // Later calls fail immediately too.
    await #expect(throws: HCError.self) { try await client.call("hello") }
}

@Test func typedCallDecodes() async throws {
    struct V: Decodable, Equatable { let version: String }
    let ch = FakeChannel { req in reply(req, .object(["version": .string("0.1.23")])) }
    let client = HCClient(channel: ch)
    await client.start()
    #expect(try await client.call("hello", as: V.self) == V(version: "0.1.23"))
}

@Test(.timeLimit(.minutes(1))) func cancellingACallThrowsCancellationAndClientKeepsWorking() async throws {
    let ch = FakeChannel { req in req["method"]?.stringValue == "slow" ? nil : reply(req, .string("ok")) }
    let client = HCClient(channel: ch)
    await client.start()
    let slow = Task { try await client.call("slow") }
    try await ch.waitForSent(count: 1)
    let started = ContinuousClock.now
    slow.cancel()
    await #expect(throws: CancellationError.self) { try await slow.value }
    #expect(ContinuousClock.now - started < .seconds(1))
    #expect(try await client.call("fast") == .string("ok"))
}

@Test(.timeLimit(.minutes(1))) func callFromAlreadyCancelledTaskThrowsCancellation() async throws {
    let ch = FakeChannel()
    let client = HCClient(channel: ch)
    await client.start()
    let t = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await client.call("never")
    }
    await #expect(throws: CancellationError.self) { try await t.value }
}

// A close on a dead link can hang; pending calls must fail before the client waits for it.
@Test(.timeLimit(.minutes(1))) func closeFailsPendingCallsEvenIfChannelCloseHangs() async throws {
    let ch = FakeChannel()
    ch.hangOnClose = true
    defer { ch.hangOnClose = false }
    let client = HCClient(channel: ch)
    await client.start()
    let pending = Task { try await client.call("terminal.list") }
    try await ch.waitForSent(count: 1)
    let started = ContinuousClock.now
    let closing = Task { await client.close() }
    await #expect(throws: HCError.closed(detail: "closed")) { try await pending.value }
    #expect(ContinuousClock.now - started < .seconds(1))
    ch.hangOnClose = false
    await closing.value
}
