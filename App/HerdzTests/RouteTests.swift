import Foundation
import Testing
@testable import Herdz
@testable import HerdzCore

@MainActor @Test func paneCardOpensChatForAgentsAndTerminalForShells() throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [
        try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#),
        try JSONValue(parsing: #"{"address":"t2","state":"live","turn":0,"foreground":{"pid":43,"argv":["-zsh"]}}"#),
    ])
    let agent = try #require(store.terminal("t1")), shell = try #require(store.terminal("t2"))
    #expect(Route.pane(agent) == .chat("t1"))
    #expect(Route.pane(shell) == .terminal("t2"))
}

@Test func pushGoesOnTheTabInUse() {
    let s = RootNavigation.State(tab: .spaces, inbox: [.chat("t1")], spaces: [.space("s1")])
    let r = RootNavigation.apply(NavigationRequest(route: .terminal("t2")), to: s)
    #expect(r == RootNavigation.State(tab: .spaces, inbox: [.chat("t1")], spaces: [.space("s1"), .terminal("t2")]))
}

@Test func aBannersChatGoesOnTheTabInUse() {
    // A banner tapped on Spaces stays on Spaces; Back returns to the space.
    let s = RootNavigation.State(tab: .spaces, inbox: [], spaces: [.space("s1")])
    let r = RootNavigation.apply(NavigationRequest(route: .chat("t9")), to: s)
    #expect(r == RootNavigation.State(tab: .spaces, inbox: [], spaces: [.space("s1"), .chat("t9")]))
}

@Test func pushingTheScreenAlreadyOnTopDoesNothing() {
    let s = RootNavigation.State(tab: .inbox, inbox: [.chat("t1"), .terminal("t1")], spaces: [])
    #expect(RootNavigation.apply(NavigationRequest(route: .terminal("t1")), to: s) == s)
}

@Test func terminalReviewGoesBackToTheChatBelow() {
    // Chat → Approve → Terminal, then the Terminal's Review: back to that chat, not a second copy on top.
    let s = RootNavigation.State(tab: .inbox, inbox: [.chat("t1"), .terminal("t1")], spaces: [])
    #expect(RootNavigation.apply(NavigationRequest(route: .chat("t1")), to: s).inbox == [.chat("t1")])
    let spaces = RootNavigation.State(tab: .spaces, inbox: [], spaces: [.space("s1"), .chat("t1"), .terminal("t1")])
    #expect(RootNavigation.apply(NavigationRequest(route: .chat("t1")), to: spaces).spaces == [.space("s1"), .chat("t1")])
}

@Test func terminalReviewPushesTheChatWhenItIsNotBelow() {
    // Opened from Spaces straight to the terminal, or a different chat below: the chat is pushed.
    #expect(RootNavigation.push(.chat("t1"), on: [.space("s1"), .terminal("t1")]) == [.space("s1"), .terminal("t1"), .chat("t1")])
    #expect(RootNavigation.push(.chat("t1"), on: [.chat("t2"), .terminal("t1")]) == [.chat("t2"), .terminal("t1"), .chat("t1")])
    #expect(RootNavigation.push(.chat("t1"), on: [.terminal("t1")]) == [.terminal("t1"), .chat("t1")])
    // Further down the stack is not "directly below": pushed.
    #expect(RootNavigation.push(.chat("t1"), on: [.chat("t1"), .space("s1"), .terminal("t1")]).count == 4)
    #expect(RootNavigation.push(.chat("t1"), on: []) == [.chat("t1")])
}

@MainActor @Test func appModelPublishesRequests() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdz-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    app.push(.terminal("t1"))
    #expect(app.navigationRequest?.route == .terminal("t1"))
    let first = app.navigationRequest?.id
    app.push(.terminal("t1"))
    #expect(app.navigationRequest?.id != first)          // the same route twice is still a new request
}

@MainActor @Test func paneMenuOffersTerminalOnlyForClaude() throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [
        try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status":{"state":"idle","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#),
        try JSONValue(parsing: #"{"address":"t2","state":"live","turn":0,"foreground":{"pid":43,"argv":["-zsh"]}}"#),
    ])
    #expect(PaneCard.offersTerminal(try #require(store.terminal("t1"))))
    #expect(!PaneCard.offersTerminal(try #require(store.terminal("t2"))))
}
