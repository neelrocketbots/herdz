import Testing
import Foundation
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func slashListFiltersAsYouType() async throws {
    let model = try composerModel(mac: FakeMac())
    #expect(model.slashMatches.isEmpty)
    model.draft = "/"
    #expect(model.slashMatches.count == min(50, BuiltinCommands.all.count))
    model.draft = "/cos"
    #expect(model.slashMatches.first?.name == "cost")
    model.draft = "/cost "
    #expect(model.slashMatches.isEmpty)
}

@MainActor @Test func pickingFillsTheDraft() async throws {
    let model = try composerModel(mac: FakeMac())
    model.draft = "/mo"
    model.pickCommand(model.slashMatches[0])
    #expect(model.draft == "/model ")
}

@MainActor @Test func customCommandsArriveFromTheCatalog() async throws {
    let runner = FakeRunner()      // answers code 3: the catalog falls back to built-ins
    let model = try composerModel(mac: FakeMac(), catalog: SlashCatalog(runner: runner))
    await model.refresh()          // locates the session (cwd /r, config dir /c)
    await model.loadCommands()
    #expect(model.commands == BuiltinCommands.all)
    #expect(runner.lines.withLock { $0.count } == 1)
    #expect(runner.lines.withLock { $0[0] }.contains("/r/.claude/commands"))
    #expect(runner.lines.withLock { $0[0] }.contains("/c/commands"))
}
