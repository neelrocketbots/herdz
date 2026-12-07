import SwiftUI

/// Two tabs: Inbox (agents by what needs you) and Spaces (the Mac's layout).
struct RootView: View {
    var body: some View {
        TabView {
            SwiftUI.Tab("Inbox", systemImage: "tray") {
                NavigationStack { InboxView().routeDestinations() }
            }
            SwiftUI.Tab("Spaces", systemImage: "square.grid.2x2") {
                NavigationStack { SpacesView().routeDestinations() }
            }
        }
    }
}

extension View {
    /// Chat, Space and Terminal screens, reachable from any stack.
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { RouteDestination(route: $0) }
    }
}

private struct RouteDestination: View {
    @Environment(AppModel.self) private var model
    let route: Route

    var body: some View {
        switch route {
        case .chat(let id): ChatView(model: model.chatModel(for: id))
        case .space(let id): SpaceView(spaceID: id)
        case .terminal(let id): TerminalView(model: model.terminalScreenModel(for: id))
        }
    }
}
