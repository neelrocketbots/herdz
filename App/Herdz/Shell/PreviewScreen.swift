#if DEBUG
import SwiftUI
import HerdzCore
import HerdzSSH

/// Screens the DEBUG launch arguments open, so the simulator can screenshot them (`-herdzPreviewTerminal`, …).
enum PreviewKind: String, CaseIterable {
    case inbox, banner, spaces, newspace, space, terminal, settings, keybar, addmac, theme, font

    static var fromLaunchArguments: PreviewKind? {
        let args = ProcessInfo.processInfo.arguments
        return allCases.first { args.contains("-herdzPreview" + $0.rawValue.capitalized) }
    }
}

/// Holds one preview model across body re-evaluations (the app's body runs again on scene-phase changes).
struct PreviewScreen: View {
    let kind: PreviewKind
    @State private var model = PreviewData.model()
    @State private var terminalScreen: TerminalScreenModel?

    var body: some View {
        Group {
            switch kind {
            case .inbox: RootView()
            case .banner:
                RootView().onAppear { model.banners.previewShow(.blocked("t2"), name: "Fix the login bug", detail: "acme-web · 2") }
            case .spaces: NavigationStack { SpacesView().routeDestinations() }
            case .newspace:
                NavigationStack { SpacesView() }
                    .sheet(isPresented: .constant(true)) { NewSpaceSheet(suggested: NewSpaceFolder.suggestion(for: model.store.layout.spaces)) }
            case .settings:
                SettingsSheet().onAppear {
                    model.previewHcVersion = "0.1.23"
                    model.previewConnectionState = .connected
                    if model.configs.macs.count == 1 {
                        model.configs.add(MacConfig(id: UUID(), name: "studio", target: SSHTarget(host: "studio", username: "me"), pinnedHostKey: nil, verified: false), makeCurrent: false)
                    }
                }
            case .keybar: NavigationStack { KeyBarEditor() }
            case .theme: NavigationStack { ThemePicker() }
            case .font: NavigationStack { FontPicker() }
            case .addmac: Color.clear.sheet(isPresented: .constant(true)) { AddMacSheet() }
            case .space: NavigationStack { SpaceView(spaceID: Self.argument(after: "-herdzPreviewSpaceID") ?? "spWeb").routeDestinations() }
            case .terminal:
                // `-herdzPreviewTerminalID t1 -herdzPreviewSend "2 more tests"`: a send into t1's prompt, refused.
                if let screen = terminalScreen {
                    NavigationStack { TerminalView(model: screen) }
                        .task {
                            guard let line = Self.argument(after: "-herdzPreviewSend") else { return }
                            try? await Task.sleep(for: .seconds(1.5))
                            screen.draft = line
                            await screen.send()
                        }
                } else {
                    Color.clear.onAppear {
                        terminalScreen = model.terminalScreenModel(for: Self.argument(after: "-herdzPreviewTerminalID") ?? "t2")
                    }
                }
            }
        }
        .environment(model)
        .environment(model.preferences)
    }

    /// The launch argument after `flag` (`-herdzPreviewSpaceID spUp`).
    static func argument(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

#Preview { PreviewScreen(kind: .terminal).preferredColorScheme(.dark) }
#endif
