import Foundation
import Observation
import HerdieCore

/// The inbox's sections, regrouped only when their inputs (`Inbox.inputs`) or the search change, and published
/// only when the sections did. The view reads this, never the store, so Herdr's frequent events don't re-render it.
@MainActor @Observable
final class InboxModel {
    private(set) var sections = InboxSections()
    var query = "" { didSet { if query != oldValue { regroup() } } }
    /// How many times the rows were grouped (tests).
    @ObservationIgnored private(set) var groupings = 0
    @ObservationIgnored private var inputs = InboxInputs(terminals: [], layout: .empty)

    func run(store: HerdrStore) async {
        for await inputs in store.watchAll({ Inbox.inputs(terminals: $0.terminals, layout: $0.layout) }) {
            self.inputs = inputs
            regroup()
        }
    }

    func regroup() {
        groupings += 1
        let new = Inbox.sections(inputs, query: query)
        if new != sections { sections = new }
    }
}
