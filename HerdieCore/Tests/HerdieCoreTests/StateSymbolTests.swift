import Testing
@testable import HerdieCore

private func terminal(_ json: String) throws -> Terminal { try JSONValue(parsing: json).decode(Terminal.self) }

@Test func toolStatesShareTheAgentIcons() {
    #expect(StateSymbol(ToolState.running) == .working)
    #expect(StateSymbol(ToolState.waitingForYou) == .needsYou)
    #expect(StateSymbol(ToolState.noResult) == .stopped)
    #expect(StateSymbol(ToolState.failed) == .failed)
    #expect(StateSymbol(ToolState.done) == .done)
}

@Test func noResultIsNotAMinusSign() {
    #expect(StateSymbol.stopped.symbol != "minus.circle")
}

@Test func terminalStates() throws {
    #expect(StateSymbol(try terminal(#"{"address":"a","status":{"state":"blocked"}}"#)) == .needsYou)
    #expect(StateSymbol(try terminal(#"{"address":"a","status":{"state":"working"}}"#)) == .working)
    #expect(StateSymbol(try terminal(#"{"address":"a","status":{"state":"done"}}"#)) == .done)
    #expect(StateSymbol(try terminal(#"{"address":"a","status":{"state":"idle"}}"#)) == nil)
    #expect(StateSymbol(try terminal(#"{"address":"a","state":"exited"}"#)) == .exited)
}

@Test func everyStateHasAWord() {
    for s in [StateSymbol.needsYou, .working, .done, .failed, .stopped, .exited] {
        #expect(!s.spoken.isEmpty && !s.symbol.isEmpty)
    }
}
