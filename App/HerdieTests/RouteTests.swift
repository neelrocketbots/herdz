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
