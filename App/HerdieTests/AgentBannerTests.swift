import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func firstSnapshotIsABaseline() {
    let b = AgentBanners()
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web", "fix") })
    #expect(b.current == nil)
}

@MainActor @Test func blockedBannerCarriesItsNames() {
    let b = AgentBanners()
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web / 2", "Fix the bug") })
    #expect(b.current?.alert == .blocked("t1"))
    #expect(b.current?.heading == "web / 2")
    #expect(b.current?.title == "Fix the bug")
}

@MainActor @Test func openChatNeverBannersAndResetStartsOver() {
    let b = AgentBanners()
    b.appeared("t1")
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web", "") })
    #expect(b.current == nil)
    b.disappeared("t1")
    b.reset()
    b.observe(["t1": AlertWatch(state: "working", turn: 2)], names: { _ in nil })
    #expect(b.current == nil)                            // a baseline again
}

@MainActor @Test func dismissOnlyClearsThatBanner() throws {
    let b = AgentBanners()
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "done", turn: 1)], names: { _ in ("web", "") })
    let id = try #require(b.current?.id)
    b.dismiss(UUID())
    #expect(b.current?.id == id)
    b.dismiss(id)
    #expect(b.current == nil)
}

@MainActor @Test func resetWithBaselineKeepsTheNextBanner() {
    let b = AgentBanners()
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.reset(baseline: ["t1": AlertWatch(state: "working", turn: 1)])
    // The identical snapshot after a reconnect is applied (or never published); then a block.
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web", "x") })
    #expect(b.current?.alert == .blocked("t1"))
}

@MainActor @Test func finishedDoesNotReplaceBlocked() {
    let b = AgentBanners()
    b.observe(["t1": AlertWatch(state: "working", turn: 1), "t2": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1), "t2": AlertWatch(state: "working", turn: 1)], names: { _ in ("web", "") })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1), "t2": AlertWatch(state: "done", turn: 1)], names: { _ in ("web", "") })
    #expect(b.current?.alert == .blocked("t1"))
}

@MainActor @Test func aChatsTerminalScreenAlsoKeepsItsBannersAway() {
    let b = AgentBanners()
    // Chat open, then its Terminal pushed: the terminal appears before the chat disappears.
    b.appeared("t1")
    b.appeared("t1")
    b.disappeared("t1")
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web", "") })
    #expect(b.current == nil)
    b.disappeared("t1")
    #expect(b.onScreenIDs.isEmpty)
    b.observe(["t1": AlertWatch(state: "working", turn: 1)], names: { _ in nil })
    b.observe(["t1": AlertWatch(state: "blocked", turn: 1)], names: { _ in ("web", "") })
    #expect(b.current?.alert == .blocked("t1"))
}
