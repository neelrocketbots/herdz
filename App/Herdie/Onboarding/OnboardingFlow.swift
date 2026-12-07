import SwiftUI
import HerdieSSH

enum OnboardingStep: Hashable { case findMac, key, checking }

struct OnboardingFlow: View {
    @State private var path: [OnboardingStep] = []
    /// A reference, not a value: `navigationDestination` keeps the closure it was first given, so a value
    /// captured there stays the empty draft and the Key and Checking steps lost the address.
    @State private var draft = DraftBox()

    var body: some View {
        @Bindable var draft = draft
        NavigationStack(path: $path) {
            WelcomeView { path.append(.findMac) }
                .navigationDestination(for: OnboardingStep.self) { step in
                    switch step {
                    case .findMac: FindMacView(draft: $draft.value) { path.append(.key) }
                    case .key: KeyView(draft: draft.value) { path.append(.checking) }
                    case .checking: CheckingView(draft: draft.value)
                    }
                }
        }
    }
}

@Observable final class DraftBox { var value = MacDraft() }

struct MacDraft: Equatable {
    var host = ""
    var username = ""
    var target: SSHTarget { SSHTarget(host: host.trimmingCharacters(in: .whitespaces), username: username.trimmingCharacters(in: .whitespaces)) }
    var isValid: Bool { !target.host.isEmpty && !target.username.isEmpty }
}
