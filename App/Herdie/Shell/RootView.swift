import SwiftUI
import HerdieCore

/// Two tabs: Inbox (agents by what needs you) and Spaces (the Mac's layout).
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = RootTab.inbox
    @State private var inboxPath: [Route] = []
    @State private var spacesPath: [Route] = []
    /// Agents blocked on you: the Inbox tab's badge, so a missed banner still leaves a trace.
    @State private var needsYou = 0

    var body: some View {
        ZStack(alignment: .top) {
        TabView(selection: $tab) {
            SwiftUI.Tab("Inbox", systemImage: "tray", value: RootTab.inbox) {
                NavigationStack(path: $inboxPath) { InboxView().routeDestinations(path: inboxPath) }
            }
            .badge(needsYou)
            SwiftUI.Tab("Spaces", systemImage: "square.grid.2x2", value: RootTab.spaces) {
                NavigationStack(path: $spacesPath) { SpacesView().routeDestinations(path: spacesPath) }
            }
        }
        AgentBannerOverlay()
        }
        .task {
            for await count in model.store.watchAll({ Inbox.needsYouCount($0.terminals) }) { needsYou = count }
        }
        .onChange(of: model.navigationRequest) { _, request in
            guard let request else { return }
            let next = RootNavigation.apply(request, to: .init(tab: tab, inbox: inboxPath, spaces: spacesPath))
            tab = next.tab
            inboxPath = next.inbox
            spacesPath = next.spaces
        }
        // Another Mac: every open chat, space and terminal was the old one's (addresses repeat across Macs).
        .onChange(of: model.macGeneration) {
            inboxPath = []
            spacesPath = []
        }
    }
}

extension View {
    /// Chat, Space and Terminal screens, reachable from any stack.
    func routeDestinations(path: [Route] = []) -> some View {
        navigationDestination(for: Route.self) { RouteDestination(route: $0, path: path) }
    }
}

private struct RouteDestination: View {
    @Environment(AppModel.self) private var model
    let route: Route
    let path: [Route]

    /// The route just under this one in the stack (the last match, in case a route repeats).
    private var below: Route? {
        guard let i = path.lastIndex(of: route), i > 0 else { return nil }
        return path[i - 1]
    }

    var body: some View {
        Group {
            switch route {
            case .chat(let id): ChatView(model: model.chatModel(for: id), routeBelow: below)
            case .space(let id): SpaceView(spaceID: id)
            case .terminal(let id): TerminalView(model: model.terminalScreenModel(for: id))
            }
        }
        // Inbox and Spaces switch at the top level only; a pushed screen gets the whole height.
        .toolbar(.hidden, for: .tabBar)
    }
}
