import SwiftUI
import HerdieCore

/// Opens a shell in a folder on the Mac, in a new space, then opens that space.
struct NewSpaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var folder: String
    @State private var error: String?
    @State private var isCreating = false

    init(suggested: String) { _folder = State(initialValue: suggested) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("/Users/you/Dev/project", text: $folder)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { Task { await create() } }
                        .accessibilityLabel("Folder on your Mac")
                } header: {
                    Text("Folder on your Mac")
                }
                if let error {
                    Section {
                        Label { Text(error) } icon: { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                            .foregroundStyle(.red)
                    }
                }
            }
            .onChange(of: folder) { error = nil }
            .navigationTitle("New space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isCreating {
                        ProgressView().accessibilityLabel("Creating")
                    } else {
                        Button("Create", systemImage: "checkmark") { Task { await create() } }
                            .disabled(NewSpaceFolder.problem(folder) != nil)
                    }
                }
            }
        }
    }

    private func create() async {
        guard !isCreating else { return }
        let path = NewSpaceFolder.normalized(folder)
        if let problem = NewSpaceFolder.problem(path) { error = problem; return }
        isCreating = true
        defer { isCreating = false }
        let deps = model.terminalDeps
        do {
            let id = try await deps.newSpace(path)
            // Herdr lays the space out a moment later: open it once it's there, so it isn't "gone" on arrival.
            let shown = await model.store.waitForSpace(id, timeout: .seconds(5))
            dismiss()
            if shown { model.push(.space(id)) }
        } catch is CancellationError {
        } catch {
            self.error = TerminalScreenModel.message(error, fallback: "Couldn't create the space.")
        }
    }
}
