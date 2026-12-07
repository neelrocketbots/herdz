import SwiftUI

@main
struct HerdleApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.isOnboarded {
                    AgentsView()
                } else {
                    OnboardingFlow()
                }
            }
            .environment(model)
            .preferredColorScheme(.dark)
            .onChange(of: scenePhase, initial: true) { _, phase in model.scenePhaseChanged(phase) }
        }
    }
}
