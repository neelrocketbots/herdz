import SwiftUI
import HerdieCore

/// A destructive pane action waiting for confirmation.
enum PaneConfirm: Identifiable {
    case close(Terminal)
    case restart(Terminal)

    var id: String {
        switch self {
        case .close(let t): "close-\(t.address)"
        case .restart(let t): "restart-\(t.address)"
        }
    }

    var title: String {
        switch self {
        case .close(let t): "Close \(t.paneTitle)?"
        case .restart(let t): "Restart \(t.paneTitle)?"
        }
    }

    var action: String {
        switch self {
        case .close: "Close"
        case .restart: "Restart"
        }
    }

    var message: String {
        switch self {
        case .close:
            "This ends what runs in it and closes the pane on your Mac."
        case .restart(let t):
            "This ends what runs in it, then runs \(t.argv.isEmpty ? "your shell" : t.argv.joined(separator: " ")) again in \(t.cwd)."
        }
    }
}

/// One space: tab chips, then a card per pane of the selected tab in layout order.
struct SpaceView: View {
    @Environment(AppModel.self) private var model
    let spaceID: String
    @State private var selectedTab: String?
    @State private var confirm: PaneConfirm?
    @State private var notice: String?

    init(spaceID: String) { self.spaceID = spaceID }

    var body: some View {
        let space = model.store.layout.space(id: spaceID)
        ScrollView {
            if let space {
                VStack(alignment: .leading, spacing: 12) {
                    Text(space.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    tabChips(space)
                    if let notice {
                        Text(notice).font(.footnote).foregroundStyle(.orange)
                    }
                    if let i = currentIndex(space) {
                        let tab = space.tabs[i]
                        LazyVStack(spacing: 12) {
                            ForEach(tab.terminals(in: model.store.terminals)) { terminal in
                                PaneCard(
                                    terminal: terminal,
                                    screen: model.terminalDeps.screen,
                                    onStop: { stop(terminal) },
                                    onClose: { confirm = .close(terminal) }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                ContentUnavailableView("This space is gone", systemImage: "square.dashed", description: Text("It was closed on your Mac."))
                    .padding(.top, 80)
            }
        }
        .background(AppBackground())
        .navigationTitle(space.map { SpaceNames.name(of: $0, terminals: model.store.terminals) } ?? "Space")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(confirm?.title ?? "", isPresented: isConfirming, titleVisibility: .visible, presenting: confirm) { c in
            Button(c.action, role: .destructive) { perform(c) }
        } message: { c in
            Text(c.message)
        }
    }

    private func tabChips(_ space: Space) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(space.tabs.enumerated()), id: \.element.id) { i, tab in
                    let selected = i == currentIndex(space)
                    Button { selectedTab = tab.id } label: {
                        Text(tab.title(at: i)).font(.subheadline.weight(selected ? .semibold : .regular)).padding(.horizontal, 4)
                    }
                    .buttonStyle(.glass)
                    .tint(selected ? Color.space(space.id) : nil)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    /// The chosen tab, else the first. A chosen tab that disappears falls back to the first.
    private func currentIndex(_ space: Space) -> Int? {
        space.tabs.firstIndex { $0.id == selectedTab } ?? (space.tabs.isEmpty ? nil : 0)
    }

    private var isConfirming: Binding<Bool> {
        Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
    }

    private func perform(_ c: PaneConfirm) {
        let deps = model.terminalDeps
        Task {
            do {
                switch c {
                case .close(let t): try await deps.close(t.address)
                case .restart(let t): try await deps.restart(t)
                }
                notice = nil
            } catch is CancellationError {
            } catch {
                notice = TerminalScreenModel.message(error, fallback: "That didn't work. Try again.")
            }
        }
    }

    private func stop(_ t: Terminal) {
        let deps = model.terminalDeps
        Task {
            do {
                let outcome = try await deps.interrupt(t.address)
                notice = outcome == "still_working" ? "\(t.paneTitle) is still running." : nil
            } catch is CancellationError {
            } catch {
                notice = TerminalScreenModel.message(error, fallback: "Couldn't stop it.")
            }
        }
    }
}
