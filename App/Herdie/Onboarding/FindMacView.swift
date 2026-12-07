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
                    if hostEdited { TailscaleOnlyWarning(host: draft.target.host) }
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

/// An address that isn't a Tailscale name or 100.64.0.0/10 IP: the installed key (`from="100.64.0.0/10…"`) refuses it,
/// so the first connect would fail as a misleading auth error. Warns; doesn't block.
struct TailscaleOnlyWarning: View {
    let host: String

    var body: some View {
        if !host.isEmpty, !TailscaleHost.isTailscale(host) {
            Label("The key works over Tailscale only (100.x or .ts.net).", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}
