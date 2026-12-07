import Foundation
import HerdieCore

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

/// A screen a banner or a menu asked for. `replace`: Inbox, on a fresh stack (a banner). Otherwise pushed on the
/// tab in use (a menu). A fresh id each time, so asking twice is two requests.
struct NavigationRequest: Equatable {
    let id = UUID()
    let route: Route
    let replace: Bool
}

enum RootNavigation {
    struct State: Equatable {
        var tab: RootTab
        var inbox: [Route]
        var spaces: [Route]
    }

    static func apply(_ request: NavigationRequest, to state: State) -> State {
        var s = state
        if request.replace {
            s.tab = .inbox
            s.inbox = [request.route]
            return s
        }
        switch s.tab {
        case .inbox: if s.inbox.last != request.route { s.inbox.append(request.route) }
        case .spaces: if s.spaces.last != request.route { s.spaces.append(request.route) }
        }
        return s
    }
}
