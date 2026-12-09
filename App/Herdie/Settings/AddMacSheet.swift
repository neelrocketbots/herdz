import SwiftUI
import HerdieSSH

/// Settings › Add Mac: the form, then Key and Checking for that Mac, without touching the one in use.
/// When the checks pass, switching is offered in words. A Mac this sheet saved but never got through the checks goes on close.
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

    private var passedMac: MacConfig? { model.configs.macs.first { $0.id == passed } }
    private var currentName: String { model.configs.current?.name ?? "this Mac" }

    var body: some View {
        @Bindable var draft = draft
        NavigationStack(path: $path) {
            AddMacForm(draft: $draft.value) {
                let r = model.draftMac(for: draft.value.target)
                if r.created { created.insert(r.mac.id) }
                path.append(.key)
            }
            .closeButton { dismiss() }
            .navigationDestination(for: OnboardingStep.self) { step in
                switch step {
                case .key: KeyView(draft: draft.value, next: { path.append(.checking) }, adding: true).closeButton { dismiss() }
                case .checking:
                    CheckingView(draft: draft.value, onDone: {
                        if passed == nil || passed == model.configs.currentID { dismiss() } else { confirmSwitch = true }
                    }, adding: true, onPassed: { passed = $0 }, onEdit: { path = [] })
                    .closeButton { dismiss() }
                case .findMac: EmptyView()
                }
            }
        }
        .confirmationDialog("Switch to \(passedMac?.name ?? "")?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Switch to \(passedMac?.name ?? "")") {
                let id = passed
                Task { if let id { await model.switchMac(to: id) }; dismiss() }
            }
            // Not `.cancel`: on iPhone the dialog is a popover, which hides a cancel button.
            Button("Keep \(currentName)") { dismiss() }
        } message: {
            Text("Herdie disconnects from \(currentName) and connects to \(passedMac?.name ?? "the new Mac").")
        }
        // A Mac whose checks passed stays saved (not current), even when the sheet closes with ✕.
        .onDisappear { model.discardDrafts(created, keeping: passed) }
    }
}

extension View {
    /// The sheet's ✕, on every step.
    func closeButton(_ close: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel("Cancel")
            }
        }
    }
}

/// "Connect a Mac": Address, User, Port in one group, one line of help, Connect pinned at the bottom.
/// The one address form: first run and Add Mac.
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

    private var badPort: Bool { !draft.port.trimmingCharacters(in: .whitespaces).isEmpty && draft.portNumber == nil }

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
                // An explicit colour: `.secondary` in a header is dimmed a second time.
                Text("The Mac that runs Herdr.").font(.body).foregroundStyle(Color(uiColor: .secondaryLabel)).textCase(nil)
                    .padding(.leading, -16).padding(.bottom, 8)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if badPort {
                        Label("Port 1–65535.", systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    }
                    Text("Tailscale name or IP.")
                    if hostEdited { TailscaleOnlyWarning(host: draft.target.host) }
                }
            }
            // At accessibility sizes a pinned button would cover the fields: it goes at the end of the form.
            if typeSize.isAccessibilitySize {
                Section { connectButton.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Connect a Mac")
        .onAppear { LocalNetworkPrompt.trigger() }
        .onChange(of: focus) { old, _ in if old == .host { hostEdited = true } }
        .toolbar {
            // The number pad has no return key.
            if focus == .port {
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Spacer()
                        Button("Done") { focus = nil }.bold()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize { connectButton.padding(.horizontal, 20).padding(.vertical, 8) }
        }
    }

    private var connectButton: some View {
        Button(action: connect) { Text("Connect").frame(maxWidth: .infinity) }
            .buttonStyle(.glassProminent).controlSize(.large)
            .disabled(!draft.isValid)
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
