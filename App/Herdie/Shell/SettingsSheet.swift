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

/// Settings, after the reference: Machines, Look, Input, Chat, More, About.
struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var prefs = prefs
        NavigationStack {
            List {
                // Machines (Task 12)
                // Look (Tasks 9 and 10)
                // Input (Task 11)
                Section("Chat") {
                    Toggle(isOn: $prefs.haptics) { Label("Haptics", systemImage: "iphone.radiowaves.left.and.right") }
                    Toggle(isOn: $prefs.autoOpenApprove) { Label("Open Approve", systemImage: "hand.raised") }
                    Toggle(isOn: $prefs.showThinking) { Label("Thinking", systemImage: "brain") }
                }
                Section("More") {
                    NavigationLink { PhoneKeyView() } label: { Label("This iPhone", systemImage: "key") }
                    LabeledContent {
                        Text("Soon")
                    } label: {
                        Label("Notifications", systemImage: "bell")
                    }
                }
                Section("About") {
                    LabeledContent("Herdie", value: SettingsInfo.appVersion(Bundle.main.infoDictionary))
                    LabeledContent("Herdr", value: SettingsInfo.version(model.hcVersion))
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Done")
                }
            }
        }
    }
}

/// The strings Settings shows.
enum SettingsInfo {
    static let missing = "—"
    static func text(_ value: String?) -> String { value ?? missing }
    static func version(_ hc: String?) -> String { hc.map { "hc \($0)" } ?? missing }

    /// "1.2 (34)".
    static func appVersion(_ info: [String: Any]?) -> String {
        guard let short = info?["CFBundleShortVersionString"] as? String else { return missing }
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    /// "neel@my-mac", with ":port" when it isn't 22.
    static func address(_ target: SSHTarget) -> String {
        "\(target.username)@\(target.host)" + (target.port == 22 ? "" : ":\(target.port)")
    }
}
