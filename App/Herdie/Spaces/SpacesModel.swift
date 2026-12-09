import Foundation
import Observation
import HerdieCore

/// The Spaces list's rows, published only when they change. The view reads this, never the store, so Herdr's
/// frequent events (status, foreground) don't rebuild every row.
@MainActor @Observable
final class SpacesModel {
    private(set) var rows: [SpaceRow] = []

    func run(store: HerdrStore) async {
        for await rows in store.watchAll({ SpacesList.rows(layout: $0.layout, terminals: $0.terminals) }) where rows != self.rows {
            self.rows = rows
        }
    }
}
