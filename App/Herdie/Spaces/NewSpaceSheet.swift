import SwiftUI
import HerdieCore

/// Opens a shell in a folder on the Mac, in a new space.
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
                } footer: {
                    Text("Herdr opens a shell there, in a new space.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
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
            guard try await deps.folderExists(path) else {
                error = "There's no folder at \(path) on your Mac."
                return
            }
            try await deps.newSpace(path)
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = TerminalScreenModel.message(error, fallback: "Couldn't create the space.")
        }
    }
}
