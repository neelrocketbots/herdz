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
