import SwiftUI
import HerdieCore
import HerdieSSH

/// The top-right gear on Inbox and Spaces.
struct SettingsButton: View {
    @State private var show = false

    var body: some View {
        Button { show = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .sheet(isPresented: $show) { SettingsSheet() }
    }
}

/// Read-only for now; the full Settings screen comes later.
struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Mac") {
                    LabeledContent("Name", value: SettingsInfo.text(model.configs.current?.name))
                    LabeledContent("Address", value: SettingsInfo.text(model.configs.current?.target.host))
                    LabeledContent("Herdr", value: SettingsInfo.version(model.hcVersion))
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Done") } }
        }
    }
}

/// The strings Settings shows.
enum SettingsInfo {
    static let missing = "—"
    static func text(_ value: String?) -> String { value ?? missing }
    static func version(_ hc: String?) -> String { hc.map { "hc \($0)" } ?? missing }
}
