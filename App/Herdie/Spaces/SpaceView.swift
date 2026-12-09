import SwiftUI
import HerdieCore

/// A pane action waiting for confirmation. Every one confirms, with words.
enum PaneConfirm: Identifiable {
    case stop(Terminal)
    case close(Terminal)
    case restart(Terminal)

    var terminal: Terminal {
        switch self {
        case .stop(let t), .close(let t), .restart(let t): t
        }
    }

    var id: String {
        switch self {
        case .stop(let t): "stop-\(t.address)"
        case .close(let t): "close-\(t.address)"
        case .restart(let t): "restart-\(t.address)"
        }
    }

    var title: String {
        switch self {
        case .stop(let t): "Stop \(t.paneTitle)?"
        case .close(let t): "Close \(t.paneTitle)?"
        case .restart(let t): "Restart \(t.paneTitle)?"
        }
    }

    var action: String {
        switch self {
        case .stop: "Stop"
        case .close: "Close"
        case .restart: "Restart"
        }
    }

    /// Tells same-titled panes apart: the folder's last part. Nil for "/" or no folder.
    var place: String? {
        let last = (terminal.cwd as NSString).lastPathComponent
        return last.isEmpty || last == "/" ? nil : last
    }

    /// Plain words: no addresses or argv (the title already names what runs).
    var message: String {
        let at = place.map { " in \($0)" } ?? ""
        return switch self {
        case .stop: "Sends Ctrl-C\(at)."
        case .close: "Ends it\(at) and closes the pane on your Mac."
        case .restart: "Ends it, then starts it again\(at)."
        }
    }

    /// Does it. Returns a notice to show on the card, or nil.
    func run(_ deps: TerminalDeps) async throws -> String? {
        switch self {
        case .stop(let t):
            let outcome = try await deps.interrupt(t.address)
            return outcome == "still_working" ? "Still running." : nil
        case .close(let t):
            try await deps.close(t.address)
            return nil
        case .restart(let t):
            try await deps.restart(t)
            return nil
        }
    }
}

/// One space: tab chips, then a card per pane of the selected tab in layout order.
struct SpaceView: View {
    @Environment(AppModel.self) private var model
    let spaceID: String
    @State private var selectedTab: String?
    @State private var confirm: PaneConfirm?
    @State private var notices: [String: String] = [:]
    /// Addresses with an action running; a second action on one is ignored.
    @State private var busy: Set<String> = []
    /// The space's own message: a new tab or terminal failed. Pane failures stay on their card.
    @State private var notice: String?
    @State private var isAddingTab = false
    @State private var isAddingTerminal = false

    init(spaceID: String) { self.spaceID = spaceID }

    var body: some View {
        let space = model.store.layout.space(id: spaceID)
        ScrollView {
            if let space {
                VStack(alignment: .leading, spacing: 12) {
                    Text(space.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    tabChips(space)
                    if let notice { Text(notice).font(.footnote).foregroundStyle(Color.needsYou) }
                    if let i = currentIndex(space) {
                        let tab = space.tabs[i]
                        let panes = tab.terminals(in: model.store.terminals)
                        let canPlace = LayoutCapabilities.newTerminal != .unsupported
                        if panes.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "rectangle.dashed").font(.largeTitle)
                                Text("No panes").font(.subheadline)
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, canPlace ? 30 : 60)
                            .accessibilityElement(children: .combine)
                        }
                        LazyVStack(spacing: 12) {
                            ForEach(panes) { terminal in
                                PaneCard(
                                    terminal: terminal,
                                    screen: model.terminalDeps.screen,
                                    onStop: { confirm = .stop(terminal) },
                                    onClose: { confirm = .close(terminal) },
                                    onRestart: canPlace ? { confirm = .restart(terminal) } : nil,
                                    onOpenTerminal: { model.push(.terminal(terminal.address)) },
                                    busy: busy.contains(terminal.address),
                                    notice: notices[terminal.address],
                                    spaceName: SpaceNames.name(of: space, terminals: model.store.terminals)
                                )
                            }
                            if canPlace {
                                NewTerminalCard(isWorking: isAddingTerminal) { addTerminal(space, tab) }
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
        .onChange(of: selectedTab) { notice = nil }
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
                        Text(tab.title(at: i, terminals: model.store.terminals)).font(.subheadline.weight(selected ? .semibold : .regular))
                            .lineLimit(1).frame(maxWidth: 200).padding(.horizontal, 4)
                    }
                    .buttonStyle(.glass)
                    .tint(selected ? Color.space(space.id) : nil)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                if LayoutCapabilities.newTab != .unsupported {
                    Button { addTab(space) } label: {
                        if isAddingTab { ProgressView().controlSize(.small) } else { Image(systemName: "plus").padding(.horizontal, 2) }
                    }
                    .buttonStyle(.glass)
                    .disabled(isAddingTab)
                    .accessibilityLabel(isAddingTab ? "Opening a new tab" : "New tab")
                }
            }
        }
    }

    /// Opens a shell in the space's folder, in a new tab, and selects that tab once it appears.
    private func addTab(_ space: Space) {
        guard !isAddingTab else { return }
        let deps = model.terminalDeps
        isAddingTab = true
        notice = nil
        Task {
            defer { isAddingTab = false }
            do {
                selectedTab = try await deps.newTab(space.id, space.folder)
            } catch is CancellationError {
            } catch {
                notice = TerminalScreenModel.message(error, fallback: "Couldn't open a new tab.")
            }
        }
    }

    /// A new shell in the space's folder, in this tab.
    private func addTerminal(_ space: Space, _ tab: HerdrTab) {
        guard !isAddingTerminal else { return }
        let deps = model.terminalDeps
        let request = NewTerminal(cwd: space.folder, spaceID: space.id, tabID: tab.id)
        isAddingTerminal = true
        notice = nil
        Task {
            defer { isAddingTerminal = false }
            do {
                try await deps.newTerminal(request)
            } catch is CancellationError {
            } catch {
                notice = TerminalScreenModel.message(error, fallback: "Couldn't open a terminal.")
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
        let address = c.terminal.address
        guard !busy.contains(address) else { return }
        busy.insert(address)
        notices[address] = nil
        notice = nil
        let deps = model.terminalDeps
        Task {
            defer { busy.remove(address) }
            do {
                notices[address] = try await c.run(deps)
            } catch is CancellationError {
            } catch {
                let message = TerminalScreenModel.message(error, fallback: "That didn't work. Try again.")
                // A restart may have replaced this card already; then say it above the cards.
                if model.store.terminals.contains(where: { $0.address == address }) {
                    notices[address] = message
                } else {
                    notice = message
                }
            }
        }
    }
}
