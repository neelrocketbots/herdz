import SwiftUI
import HerdieCore

/// Settings › Key bar: the keys in the bar (drag to reorder, swipe to remove; never empty), and the rest of the
/// catalog to add. Chat's key row and the Terminal screen both use this bar.
struct KeyBarEditor: View {
    @Environment(Preferences.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The key just added: scrolled to and highlighted for a moment, since it lands at the end of the list.
    @State private var added: KeyBarItem?

    var body: some View {
        @Bindable var prefs = prefs
        ScrollViewReader { proxy in
        List {
            Section {
                KeyBar(items: prefs.keyBar) { _ in }
                    .accessibilityHidden(true)
                    .listRowBackground(Color.clear)
            }
            Section("In the bar") {
                ForEach(prefs.keyBar, id: \.self) { item in
                    KeyBarItemRow(item: item)
                        .id(item)
                        .listRowBackground(item == added ? Color.accentColor.opacity(0.18) : nil)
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
                        Button { add(item, proxy: proxy) } label: { Label(item.spokenName, systemImage: item.symbol ?? "plus") }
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
        .task(id: added) {
            guard added != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { withAnimation { added = nil } }
        }
        }
    }

    private func add(_ item: KeyBarItem, proxy: ScrollViewProxy) {
        prefs.keyBar.append(item)
        added = item
        AccessibilityNotification.Announcement("Added \(item.spokenName)").post()
        Task { @MainActor in
            // After the new row is laid out.
            try? await Task.sleep(for: .milliseconds(100))
            if reduceMotion { proxy.scrollTo(item, anchor: .center) } else { withAnimation { proxy.scrollTo(item, anchor: .center) } }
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
