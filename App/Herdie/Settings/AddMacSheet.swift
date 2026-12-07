import SwiftUI
import HerdieSSH

/// Settings › Add Mac: the form, then Key and Checking for that Mac, without touching the one in use.
/// When the checks pass, switching is offered in words. A Mac this sheet saved but never finished goes on Cancel.
struct AddMacSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// A reference, as in `OnboardingFlow`: `navigationDestination` keeps its first closure, so a captured value goes stale.
    @State private var draft = DraftBox()
    @State private var path: [OnboardingStep] = []
    /// Saved by this sheet (one per address tried); all but a passed one go when the sheet closes.
    @State private var created: Set<UUID> = []
    @State private var passed: UUID?
    @State private var confirmSwitch = false

    private var draftMac: MacConfig? { model.configs.macs.first { $0.target == draft.value.target } }
    private var currentName: String { model.configs.current?.name ?? "this Mac" }

    var body: some View {
        @Bindable var draft = draft
        NavigationStack(path: $path) {
            AddMacForm(draft: $draft.value) {
                let r = model.draftMac(for: draft.value.target)
                if r.created { created.insert(r.mac.id) }
                path.append(.key)
            }
            .navigationDestination(for: OnboardingStep.self) { step in
                switch step {
                case .key: KeyView(draft: draft.value, next: { path.append(.checking) }, adding: true)
                case .checking:
                    CheckingView(draft: draft.value, onDone: {
                        guard let mac = draftMac else { return }
                        passed = mac.id
                        if mac.id == model.configs.currentID { dismiss() } else { confirmSwitch = true }
                    }, adding: true)
                case .findMac: EmptyView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
                }
            }
        }
        .confirmationDialog("Switch to \(draftMac?.name ?? "")?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Switch to \(draftMac?.name ?? "")") {
                let id = passed
                Task { if let id { await model.switchMac(to: id) }; dismiss() }
            }
            Button("Keep \(currentName)", role: .cancel) { dismiss() }
        } message: {
            Text("Herdie disconnects from \(currentName) and connects to \(draftMac?.name ?? "the new Mac").")
        }
        .onDisappear {
            for id in created where id != passed { model.discardDraftMac(id) }
        }
    }
}

/// "Connect a Mac": Address, User, Port in one group, one line of help, Connect pinned at the bottom.
struct AddMacForm: View {
    @Binding var draft: MacDraft
    let connect: () -> Void
    private enum Field { case host, username, port }
    @FocusState private var focus: Field?
    /// The Tailscale warning waits until the address field is left, not the first keystroke.
    @State private var hostEdited = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// One label column, so the fields line up (stacked at accessibility sizes).
    @ScaledMetric(relativeTo: .body) private var labelWidth = 84.0

    var body: some View {
        Form {
            Section {
                row("Address") {
                    TextField("my-mac or 100.x.y.z", text: $draft.host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .focused($focus, equals: .host).submitLabel(.next).onSubmit { focus = .username }
                }
                row("User") {
                    TextField("Mac username", text: $draft.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .port }
                }
                row("Port") {
                    TextField("22", text: $draft.port).keyboardType(.numberPad).focused($focus, equals: .port)
                }
            } header: {
                // The subtitle, right under the title as in the reference.
                Text("The Mac that runs Herdr.").font(.body).foregroundStyle(.secondary).textCase(nil)
                    .padding(.leading, -16).padding(.bottom, 8)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tailscale name or IP.")
                    if hostEdited { TailscaleOnlyWarning(host: draft.target.host) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Connect a Mac")
        .onAppear { LocalNetworkPrompt.trigger() }
        .onChange(of: focus) { old, _ in if old == .host { hostEdited = true } }
        .safeAreaInset(edge: .bottom) {
            Button(action: connect) { Text("Connect").frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent).controlSize(.large)
                .disabled(!draft.isValid)
                .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    private func row(_ label: String, @ViewBuilder field: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(label).frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            field().accessibilityLabel(label)
        }
        .frame(minHeight: 44)
    }
}
