import SwiftUI

/// Two tabs: Inbox (agents by what needs you) and Spaces (the Mac's layout).
struct RootView: View {
    @State private var inboxPath: [Route] = []
    @State private var spacesPath: [Route] = []

    var body: some View {
        TabView {
            SwiftUI.Tab("Inbox", systemImage: "tray") {
                NavigationStack(path: $inboxPath) {
                    InboxView().routeDestinations(path: inboxPath)
                }
                .environment(\.pushRoute, PushRouteAction { inboxPath.append($0) })
            }
            SwiftUI.Tab("Spaces", systemImage: "square.grid.2x2") {
                NavigationStack(path: $spacesPath) {
                    SpacesView().routeDestinations(path: spacesPath)
                }
                .environment(\.pushRoute, PushRouteAction { spacesPath.append($0) })
            }
        }
    }
}

/// Pushes a route on the stack a screen sits in, for screens that can't use a `NavigationLink` (a sheet's button).
struct PushRouteAction {
    let push: (Route) -> Void
    func callAsFunction(_ route: Route) { push(route) }
}

extension EnvironmentValues {
    /// Nil outside a tab's stack (previews): nothing can be pushed.
    @Entry var pushRoute: PushRouteAction? = nil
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
