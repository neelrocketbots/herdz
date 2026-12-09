import SwiftUI
import HerdieCore
import HerdieSSH

/// A saved Mac's dot: only the current one has a live link.
enum MachineStatus: Equatable {
    case connected, connecting, failed, offline, other

    static func of(macID: UUID, currentID: UUID?, state: ConnectionState?) -> MachineStatus {
        guard macID == currentID else { return .other }
        switch state {
        case .connected?: return .connected
        case .connecting?, .reconnecting?: return .connecting
        case .failed?: return .failed
        case .idle?, nil: return .offline
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .connecting: .orange
        case .failed: .red
        case .offline, .other: .gray
        }
    }

    var word: String {
        switch self {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .failed: "Can't connect"
        case .offline: "Not connected"
        case .other: "Saved"
        }
    }
}

/// Dot · name · a check on the current Mac.
struct MachineRow: View {
    let mac: MacConfig
    let status: MachineStatus
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(status.color).frame(width: 9, height: 9)
            Text(mac.name).lineLimit(1)
            Spacer(minLength: 8)
            if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint) }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mac.name)
        .accessibilityValue([status.word, isCurrent ? "Current" : nil].compactMap { $0 }.joined(separator: ", "))
    }
}

/// One saved Mac: where it is, its Herdr and host key, Edit, and Use / Forget, each confirmed in words.
struct MacDetailView: View {
    let macID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSwitch = false
    @State private var confirmForget = false
    @State private var editing = false

    private var mac: MacConfig? { model.configs.macs.first { $0.id == macID } }
    private var isCurrent: Bool { model.configs.currentID == macID }
    private var currentName: String { model.configs.current?.name ?? "this Mac" }

    var body: some View {
        List {
            if let mac {
                Section {
                    LabeledContent("Address", value: SettingsInfo.address(mac.target))
                    LabeledContent("Herdr", value: isCurrent ? SettingsInfo.version(model.hcVersion) : SettingsInfo.missing)
                }
                if let pinned = mac.pinnedHostKey {
                    Section("Host key") { HostKeyFingerprintView(openSSH: pinned) }
                }
                if !isCurrent {
                    Section {
                        Button { confirmSwitch = true } label: { Label("Use this Mac", systemImage: "arrow.left.arrow.right") }
                            .disabled(!mac.verified || mac.pinnedHostKey == nil)
                    }
                }
                Section {
                    Button(role: .destructive) { confirmForget = true } label: { Label("Forget \(mac.name)…", systemImage: "trash") }
                }
            }
        }
        .navigationTitle(mac?.name ?? "")
        .toolbar {
            if mac != nil { ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } } }
        }
        // The Add Mac form and its checks; the address changes only once they pass.
        .sheet(isPresented: $editing) { if let mac { AddMacSheet(editing: mac) } }
        .confirmationDialog("Switch to \(mac?.name ?? "")?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Switch to \(mac?.name ?? "")") { Task { await model.switchMac(to: macID); dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Herdie disconnects from \(currentName). Open chats close.")
        }
        .confirmationDialog("Forget \(mac?.name ?? "")?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget \(mac?.name ?? "")", role: .destructive) { Task { await model.forgetMac(macID); dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if isCurrent {
                Text("Removes \(mac?.name ?? ""), its host key and saved chats. Herdie then uses another saved Mac, or starts setup. This iPhone's key stays in the Mac's ~/.ssh/authorized_keys.")
            } else {
                Text("Removes \(mac?.name ?? "") and its host key. This iPhone's key stays in the Mac's ~/.ssh/authorized_keys.")
            }
        }
    }
}
