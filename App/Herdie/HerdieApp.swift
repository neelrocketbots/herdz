import SwiftUI

@main
struct HerdieApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-herdiePreviewAgents") {
                    AgentsView().environment(AgentsPreviewData.model())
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
                    AgentsView()
                } else {
                    OnboardingFlow()
                }
                #else
                if model.isOnboarded {
                    AgentsView()
                } else {
                    OnboardingFlow()
                }
                #endif
            }
            .environment(model)
            .preferredColorScheme(.dark)
            .onChange(of: scenePhase, initial: true) { _, phase in model.scenePhaseChanged(phase) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                model.trimChatModels()
            }
        }
    }
}
