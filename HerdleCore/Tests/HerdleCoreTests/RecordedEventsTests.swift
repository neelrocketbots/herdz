import Testing
@testable import HerdleCore

@MainActor
@Test func recordedEventsApplyCleanly() throws {
    let lines = try Fixture.text("recorded-events.jsonl").split(separator: "\n")
    let events = try lines.map { try #require(HerdrEvent(params: JSONValue(parsing: String($0)))) }
    #expect(!events.isEmpty)
    let store = HerdrStore()
    store.applySnapshot(seq: 0, terminals: [])
    for e in events { store.apply(e) }
    // Every terminal touched by a status event still decodes.
    for id in Set(events.filter { $0.type == "status" }.compactMap(\.terminal)) {
        #expect(store.terminal(id) != nil, "terminal \(id) failed to decode after patches")
    }
    // The data of a status event carries a `status` key (the shape the store relies on).
    #expect(events.contains { $0.type == "status" && $0.data["status"] != nil })
}
