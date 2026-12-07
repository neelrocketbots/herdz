import SwiftUI
import HerdieCore

/// Settings › Key bar: the keys in the bar (drag to reorder, swipe to remove; never empty), and the rest of the
/// catalog to add. Chat's key row and the Terminal screen both use this bar.
struct KeyBarEditor: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        List {
            Section {
                KeyBar(items: prefs.keyBar) { _ in }
                    .accessibilityHidden(true)
                    .listRowBackground(Color.clear)
            }
            Section("In the bar") {
                ForEach(prefs.keyBar, id: \.self) { item in
                    KeyBarItemRow(item: item)
                }
                .onMove { prefs.keyBar.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { prefs.keyBar = KeyBarLayout.removing($0, from: prefs.keyBar) }
                .deleteDisabled(prefs.keyBar.count <= 1)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Key bar")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let more = KeyBarLayout.available(in: prefs.keyBar)
                Menu {
                    ForEach(more, id: \.self) { item in
                        Button { prefs.keyBar.append(item) } label: { Label(item.spokenName, systemImage: item.symbol ?? "plus") }
                    }
                } label: { Image(systemName: "plus") }
                    .disabled(more.isEmpty)
                    .accessibilityLabel("Add key")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { prefs.keyBar = KeyBarLayout.standard } label: { Image(systemName: "arrow.counterclockwise") }
                    .accessibilityLabel("Reset keys")
            }
        }
    }
}

/// A key as the bar draws it, with its spoken name beside it.
private struct KeyBarItemRow: View {
    @Environment(\.dynamicTypeSize) private var type
    let item: KeyBarItem
    private var cap: some View {
        KeyCap(item: item)
            .frame(minWidth: 64, minHeight: 32)
            .glassEffect(.regular, in: .capsule)
    }
    private var name: some View { Text(item.spokenName).foregroundStyle(.primary) }
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout { cap; name }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenName)
    }
}
