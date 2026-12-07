/// Where a NavigationLink goes. Each tab's stack resolves these in `routeDestinations()` (Task 13).
enum Route: Hashable {
    case chat(String)       // terminal address
    case space(String)      // space id
    case terminal(String)   // terminal address
}
