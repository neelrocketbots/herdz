import SwiftUI
import HerdzCore
import HerdzSSH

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
                                       isCurrent: mac.id == model.configs.currentID,
                                       others: model.configs.macs,
                                       hcVersion: model.hcVersion)
                        }
                    }
                    Button { addingMac = true } label: { row("Add Mac", "plus") }
                }
                Section("Look") {
                    // One icon: the row's own. The value is the choice's word.
                    NavigationLink { AppearancePicker() } label: {
                        LabeledContent { Text(prefs.appearance.title) } label: { row("Appearance", "circle.lefthalf.filled") }
                    }
                    NavigationLink { ThemePicker() } label: {
                        LabeledContent { Text(prefs.terminalTheme.name) } label: { row("Terminal theme", "apple.terminal") }
                    }
                    NavigationLink { FontPicker() } label: {
                        LabeledContent {
                            Text("\(prefs.terminalFont.isEmpty ? "System" : prefs.terminalFont) \(Int(prefs.terminalFontSize))")
                        } label: { row("Font", "textformat") }
                    }
                }
                Section("Input") {
                    NavigationLink { KeyBarEditor() } label: {
                        LabeledContent { Text("\(prefs.keyBar.count)") } label: { row("Key bar", "keyboard") }
                    }
                    .accessibilityValue("\(prefs.keyBar.count) keys")
                }
                Section("Chat") {
                    toggle("Haptics", "iphone.radiowaves.left.and.right", $prefs.haptics)
                    toggle("Open Approve", "hand.raised", $prefs.autoOpenApprove)
                    toggle("Thinking", "brain", $prefs.showThinking)
                    toggle("Tool calls", "wrench.and.screwdriver", $prefs.showTools)
                    toggle("Send after dictation", "paperplane", $prefs.sendAfterDictation)
                }
                Section("More") {
                    NavigationLink { PhoneKeyView() } label: { row("This iPhone", "key") }
                }
                Section("About") {
                    LabeledContent("Herdz", value: SettingsInfo.appVersion(Bundle.main.infoDictionary))
                    LabeledContent("Herdr", value: SettingsInfo.version(model.hcVersion))
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $addingMac) { AddMacSheet() }
            .toolbar {
                // Leading, like every other sheet's close.
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
    }
}

extension SettingsSheet {
    /// At accessibility sizes the icon goes, so the label wraps at word boundaries instead of mid-word.
    @ViewBuilder func row(_ title: LocalizedStringKey, _ icon: String) -> some View {
        if typeSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: icon) }
    }

    func toggle(_ title: LocalizedStringKey, _ icon: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { row(title, icon) }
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
