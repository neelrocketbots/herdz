import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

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
    let r = RootNavigation.apply(NavigationRequest(route: .terminal("t2"), replace: false), to: s)
    #expect(r == RootNavigation.State(tab: .spaces, inbox: [.chat("t1")], spaces: [.space("s1"), .terminal("t2")]))
}

@Test func openReplacesTheInboxStack() {
    let s = RootNavigation.State(tab: .spaces, inbox: [.chat("t1"), .space("s1")], spaces: [.space("s1")])
    let r = RootNavigation.apply(NavigationRequest(route: .chat("t9"), replace: true), to: s)
    #expect(r == RootNavigation.State(tab: .inbox, inbox: [.chat("t9")], spaces: [.space("s1")]))
}

@Test func pushingTheScreenAlreadyOnTopDoesNothing() {
    let s = RootNavigation.State(tab: .inbox, inbox: [.chat("t1"), .terminal("t1")], spaces: [])
    #expect(RootNavigation.apply(NavigationRequest(route: .terminal("t1"), replace: false), to: s) == s)
}

@MainActor @Test func appModelPublishesRequests() throws {
    let defaults = try #require(UserDefaults(suiteName: "herdie-tests-\(UUID())"))
    let app = AppModel(configs: MacConfigStore(defaults: defaults), defaults: defaults)
    app.push(.terminal("t1"))
    #expect(app.navigationRequest?.route == .terminal("t1"))
    #expect(app.navigationRequest?.replace == false)
    let first = app.navigationRequest?.id
    app.push(.terminal("t1"))
    #expect(app.navigationRequest?.id != first)          // the same route twice is still a new request
    app.open(.chat("t2"))
    #expect(app.navigationRequest?.replace == true)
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
