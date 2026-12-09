import Foundation
import HerdzCore

/// Where a NavigationLink goes. Each tab's stack resolves these in `routeDestinations()`.
enum Route: Hashable {
    case chat(String)       // terminal address
    case space(String)      // space id
    case terminal(String)   // terminal address

    /// A pane card opens its agent's chat, or the raw terminal for anything else.
    static func pane(_ terminal: Terminal) -> Route {
        terminal.isClaudeAgent ? .chat(terminal.address) : .terminal(terminal.address)
    }
}

enum RootTab: Hashable { case inbox, spaces }

/// A screen a banner or a menu asked for, pushed on the tab in use. A fresh id each time, so asking twice is
/// two requests.
struct NavigationRequest: Equatable {
    let id = UUID()
    let route: Route
}

enum RootNavigation {
    struct State: Equatable {
        var tab: RootTab
        var inbox: [Route]
        var spaces: [Route]
    }

    /// Pushes the route on the tab in use. Already on top: nothing. Directly below the top (Chat → Terminal,
    /// then the Terminal's Review asks for that chat): goes back to it, so the stack never holds the chat twice.
    static func apply(_ request: NavigationRequest, to state: State) -> State {
        var s = state
        switch s.tab {
        case .inbox: s.inbox = push(request.route, on: s.inbox)
        case .spaces: s.spaces = push(request.route, on: s.spaces)
        }
        return s
    }

    static func push(_ route: Route, on path: [Route]) -> [Route] {
        if path.last == route { return path }
        if path.dropLast().last == route { return Array(path.dropLast()) }
        return path + [route]
    }
}
