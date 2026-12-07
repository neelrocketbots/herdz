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
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var addingMac = false

    var body: some View {
        @Bindable var prefs = prefs
        NavigationStack {
            List {
                Section("Machines") {
                    ForEach(model.configs.macs) { mac in
                        NavigationLink { MacDetailView(macID: mac.id) } label: {
                            MachineRow(mac: mac,
                                       status: MachineStatus.of(macID: mac.id, currentID: model.configs.currentID, state: model.connectionState),
                                       isCurrent: mac.id == model.configs.currentID)
                        }
                    }
                    Button { addingMac = true } label: { Label("Add Mac", systemImage: "plus") }
                }
                Section("Look") {
                    Picker(selection: $prefs.appearance) {
                        ForEach(Appearance.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.navigationLink)
                    NavigationLink { ThemePicker() } label: {
                        LabeledContent { Text(prefs.terminalTheme.name) } label: { Label("Terminal theme", systemImage: "apple.terminal") }
                    }
                    NavigationLink { FontPicker() } label: {
                        LabeledContent {
                            Text("\(prefs.terminalFont.isEmpty ? "System" : prefs.terminalFont) \(Int(prefs.terminalFontSize))")
                        } label: { Label("Font", systemImage: "textformat") }
                    }
                }
                Section("Input") {
                    NavigationLink { KeyBarEditor() } label: {
                        LabeledContent { Text("\(prefs.keyBar.count)") } label: { Label("Key bar", systemImage: "keyboard") }
                    }
                    .accessibilityValue("\(prefs.keyBar.count) keys")
                }
                Section("Chat") {
                    toggle("Haptics", "iphone.radiowaves.left.and.right", $prefs.haptics)
                    toggle("Open Approve", "hand.raised", $prefs.autoOpenApprove)
                    toggle("Thinking", "brain", $prefs.showThinking)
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
            .sheet(isPresented: $addingMac) { AddMacSheet() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Done")
                }
            }
        }
    }
}

extension SettingsSheet {
    /// At accessibility sizes the icon goes, so the label wraps at word boundaries.
    func toggle(_ title: LocalizedStringKey, _ icon: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            if typeSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: icon) }
        }
        .accessibilityLabel(Text(title))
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
