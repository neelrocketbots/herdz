import SwiftUI
import HerdzCore

/// The top of a tab's root screen, the same on Inbox and Spaces: the title with the Mac's name under it,
/// an always-visible search field, and New space and Settings.
struct TabRootChrome: ViewModifier {
    let title: String
    @Binding var query: String
    let prompt: String
    @Environment(AppModel.self) private var model
    @State private var showNewSpace = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationSubtitle(model.configs.current?.name ?? "")
            // Inline, always: the always-visible search drawer lays the title out inline anyway, and
            // `.automatic` flipped it to large once scrolled.
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            .toolbar {
                if LayoutCapabilities.newSpace != .unsupported {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showNewSpace = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New space")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
            }
            .sheet(isPresented: $showNewSpace) {
                NewSpaceSheet(suggested: NewSpaceFolder.suggestion(for: model.store.layout.spaces))
                    .presentationDetents([.medium])
            }
    }
}

extension View {
    func tabRootChrome(_ title: String, query: Binding<String>, prompt: String) -> some View {
        modifier(TabRootChrome(title: title, query: query, prompt: prompt))
    }
}
