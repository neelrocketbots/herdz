import SwiftUI
import HerdieSSH

struct FindMacView: View {
    @Binding var draft: MacDraft
    let next: () -> Void
    private enum Field { case host, username }
    @FocusState private var focus: Field?
    /// The Tailscale warning waits until the address field is left, not the first keystroke.
    @State private var hostEdited = false

    var body: some View {
        Form {
            Section {
                TextField("my-mac or 100.x.y.z", text: $draft.host)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .focused($focus, equals: .host).submitLabel(.next)
                    .onSubmit { focus = .username }
                TextField("Mac username", text: $draft.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .username).submitLabel(.continue)
                    .onSubmit { if draft.isValid { next() } }
            } header: {
                Text("Address")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your Mac's Tailscale name or IP, and the account you log in with.")
                    if hostEdited, !draft.target.host.isEmpty, !TailscaleHost.isTailscale(draft.target.host) {
                        Label("Herdie connects over Tailscale only (100.x or .ts.net).", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .navigationTitle("Find your Mac")
        .onAppear { LocalNetworkPrompt.trigger() }
        .onChange(of: focus) { old, _ in if old == .host { hostEdited = true } }
        .safeAreaInset(edge: .bottom) {
            Button(action: next) { Text("Continue").frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent).controlSize(.large)
                .disabled(!draft.isValid)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Color.appBackground, ignoresSafeAreaEdges: .bottom)
        }
    }
}
