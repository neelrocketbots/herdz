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
                    // The same form as Settings › Add Mac.
                    case .findMac:
                        AddMacForm(draft: $draft.value, title: "Connect a Mac") { path.append(.key) }
                            .scrollContentBackground(.hidden).background(AppBackground())
                    case .key: KeyView(draft: draft.value) { path.append(.checking) }
                    case .checking: CheckingView(draft: draft.value, onEdit: { path = [.findMac] })
                    }
                }
        }
    }
}

@Observable final class DraftBox {
    var value: MacDraft
    init(_ value: MacDraft = MacDraft()) { self.value = value }
}

struct MacDraft: Equatable {
    var host = ""
    var username = ""
    var port = "22"

    init(host: String = "", username: String = "", port: String = "22") {
        self.host = host
        self.username = username
        self.port = port
    }

    /// A saved Mac's address, to edit.
    init(target: SSHTarget) { self.init(host: target.host, username: target.username, port: String(target.port)) }
    /// 1–65535, or nil.
    var portNumber: Int? { Int(port.trimmingCharacters(in: .whitespaces)).flatMap { (1...65535).contains($0) ? $0 : nil } }
    var target: SSHTarget {
        SSHTarget(host: host.trimmingCharacters(in: .whitespaces), port: portNumber ?? 22, username: username.trimmingCharacters(in: .whitespaces))
    }
    var isValid: Bool { !target.host.isEmpty && !target.username.isEmpty && portNumber != nil }
}
