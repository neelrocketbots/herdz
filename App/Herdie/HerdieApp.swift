import SwiftUI

@main
struct HerdieApp: App {
    @State private var model = AppModel.forApp()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let kind = PreviewKind.fromLaunchArguments {
                    PreviewScreen(kind: kind)
                } else if ProcessInfo.processInfo.arguments.contains("-herdiePreviewWelcome") {
                    OnboardingFlow()
                } else if ProcessInfo.processInfo.arguments.contains("-herdiePreviewFindMac") {
                    NavigationStack { FindMacView(draft: .constant(MacDraft(host: "my-mac", username: "me"))) {} }
                } else if ProcessInfo.processInfo.arguments.contains("-herdiePreviewChecking") {
                    NavigationStack { CheckingView(draft: MacDraft(host: "my-mac.ts.net", username: "me")) }
                } else if ProcessInfo.processInfo.arguments.contains("-herdiePreviewChat") {
                    ChatPreviewScreen()
                } else if let mode = UserDefaults.standard.string(forKey: "herdiePreviewFile") {
                    FilePreviewDebugScreen(mode: mode)
                } else if model.isOnboarded {
                    RootView()
                } else {
                    OnboardingFlow()
                }
                #else
                if model.isOnboarded {
                    RootView()
                } else {
                    OnboardingFlow()
                }
                #endif
            }
            .environment(model)
            .environment(model.preferences)
            #if DEBUG
            .task { await DebugLaunch.run(model) }
            #endif
            .onChange(of: model.preferences.appearance, initial: true) { _, appearance in AppearanceApplier.apply(appearance) }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { AppearanceApplier.apply(model.preferences.appearance) }   // the window exists by now
                model.scenePhaseChanged(phase)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                model.trimChatModels()
            }
        }
    }
}
