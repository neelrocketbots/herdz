import Foundation
import Testing
@testable import HerdieCore

@MainActor
struct PullToReloadTests {
    let slowHeartbeat = ConnectionController.Timing(heartbeatTimeout: .seconds(30), backoff: [.milliseconds(10)])

    @Test func connectedResyncsOtherwiseRestarts() {
        #expect(ConnectionState.connected.pullAction == .resync)
        for state: ConnectionState in [.idle, .connecting, .reconnecting(attempt: 1, lastError: nil), .failed(.hcTooOld("0.1.1"))] {
            #expect(state.pullAction == .restart)
        }
    }

    @Test func resyncAppliesListingAndLayout() async throws {
        let opener = FakeOpener(terminals: [try Fixture.json("terminal-claude.json")])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: slowHeartbeat, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        #expect(store.agents.map(\.address) == ["t16"])
        opener.listed = [try Fixture.json("terminal-claude.json"), try Fixture.json("terminal-shell.json")]
        let docGets = { opener.channel(0).sent.filter { $0.contains(#""doc.get""#) }.count }
        #expect(docGets() == 1)
        #expect(await c.resync())
        #expect(store.terminals.count == 2)
        #expect(docGets() == 2)
        #expect(opener.openCount == 3)   // the live session is kept
        await c.disconnect()
    }

    @Test func resyncRepairsAMissingAgent() async throws {
        let opener = FakeOpener(terminals: [])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: slowHeartbeat, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        #expect(store.agents.isEmpty)
        opener.listed = [try Fixture.json("terminal-claude.json")]
        #expect(await c.resync())
        #expect(store.agents.map(\.address) == ["t16"])
        await c.disconnect()
    }

    @Test func resyncWithoutSessionDoesNothing() async {
        let c = ConnectionController(store: HerdrStore(), timing: slowHeartbeat, makeOpener: { FakeOpener(terminals: []) }, mapError: ConnectionError.from)
        #expect(await c.resync() == false)
    }

    /// The listing has no seq: the store keeps its own, so later events apply and stale ones drop.
    @Test func resyncKeepsSeqHandling() async throws {
        let t = try Fixture.json("terminal-claude.json")
        let opener = FakeOpener(terminals: [t])
        let store = HerdrStore()
        let c = ConnectionController(store: store, timing: slowHeartbeat, makeOpener: { opener }, mapError: ConnectionError.from)
        c.connect()
        try await waitUntil { c.state == .connected }
        let tj = try t.serialized()
        opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"missed","params":{"seq":50,"terminals":["# + tj + #"]}}"#)
        try await waitUntil { store.seq == 50 }
        #expect(await c.resync())
        #expect(store.seq == 50)
        #expect(!store.apply(HerdrEvent(type: "status", terminal: "t16", seq: 40, data: [:])))
        opener.channel(1).receive(#"{"jsonrpc":"2.0","method":"event","params":{"type":"status","terminal":"t16","seq":51,"data":{"status":{"app":"claude-code","state":"blocked"}}}}"#)
        try await waitUntil { store.groups.needsYou.count == 1 }
        #expect(store.seq == 51)
        await c.disconnect()
    }
}
