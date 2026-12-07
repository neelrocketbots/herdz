#if DEBUG
import SwiftUI

/// Screens the DEBUG launch arguments open, so the simulator can screenshot them (`-herdiePreviewTerminal`, …).
enum PreviewKind: String, CaseIterable {
    case inbox, spaces, space, terminal, settings

    static var fromLaunchArguments: PreviewKind? {
        let args = ProcessInfo.processInfo.arguments
        return allCases.first { args.contains("-herdiePreview" + $0.rawValue.capitalized) }
    }
}

/// Holds one preview model across body re-evaluations (the app's body runs again on scene-phase changes).
struct PreviewScreen: View {
    let kind: PreviewKind
    @State private var model = PreviewData.model()

    var body: some View {
        Group {
            switch kind {
            case .inbox: RootView()
            case .spaces: NavigationStack { SpacesView().routeDestinations() }
            case .settings: SettingsSheet().onAppear { model.previewHcVersion = "0.1.23" }
            case .space: NavigationStack { SpaceView(spaceID: "spWeb").routeDestinations() }
            case .terminal: NavigationStack { TerminalView(model: model.terminalScreenModel(for: "t2")) }
            }
        }
        .environment(model)
    }
}

#Preview { PreviewScreen(kind: .terminal).preferredColorScheme(.dark) }
#endif
