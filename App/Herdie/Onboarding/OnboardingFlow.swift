import SwiftUI
import HerdieSSH

enum OnboardingStep: Hashable { case findMac, key, checking }

struct OnboardingFlow: View {
    @State private var path: [OnboardingStep] = []
    @State private var draft = MacDraft()

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView { path.append(.findMac) }
                .navigationDestination(for: OnboardingStep.self) { step in
                    switch step {
                    case .findMac: FindMacView(draft: $draft) { path.append(.key) }
                    case .key: KeyView(draft: draft) { path.append(.checking) }
                    case .checking: CheckingView(draft: draft)
                    }
                }
        }
    }
}

struct MacDraft: Equatable {
    var host = ""
    var username = ""
    var target: SSHTarget { SSHTarget(host: host.trimmingCharacters(in: .whitespaces), username: username.trimmingCharacters(in: .whitespaces)) }
    var isValid: Bool { !target.host.isEmpty && !target.username.isEmpty }
}
