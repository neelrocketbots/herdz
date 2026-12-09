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
        case .connected: .done
        case .connecting: .needsYou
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

/// Dot · name over a status line · a check on the current Mac. At accessibility sizes the name wraps.
struct MachineRow: View {
    let mac: MacConfig
    let status: MachineStatus
    let isCurrent: Bool
    /// The other saved Macs: a shared host shows the user too.
    var others: [MacConfig] = []
    var hcVersion: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let detail = MachineRow.detail(mac: mac, status: status, others: others, hcVersion: hcVersion)
        let dot = Circle().fill(status.color).frame(width: 9, height: 9)
        let check = Image(systemName: "checkmark").foregroundStyle(.tint)
        let text = VStack(alignment: .leading, spacing: 1) {
            Text(mac.name)
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
        }
        Group {
            if typeSize.isAccessibilitySize {
                // The dot and check go above, so the name has the row's whole width.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) { dot; if isCurrent { check } }
                    text
                }
            } else {
                HStack(spacing: 12) {
                    dot
                    text
                    Spacer(minLength: 8)
                    if isCurrent { check }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mac.name)
        .accessibilityValue([isCurrent ? "Current" : nil, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// "Connected · hc 0.1.23 · my-mac" for the current Mac, "studio.local" for another: the state (current
    /// only), Herdr's version when connected, and where it is: the host, or user@host when another saved Mac
    /// shares the host. The host is left out when it is the name.
    nonisolated static func detail(mac: MacConfig, status: MachineStatus, others: [MacConfig], hcVersion: String?) -> String {
        let host = mac.target.host
        let shared = others.contains { $0.id != mac.id && $0.target.host.caseInsensitiveCompare(host) == .orderedSame }
        let place: String? = shared ? "\(mac.target.username)@\(host)" : (host.caseInsensitiveCompare(mac.name) == .orderedSame ? nil : host)
        var parts: [String] = []
        if status != .other { parts.append(status.word) }
        if status == .connected, let hcVersion { parts.append("hc \(hcVersion)") }
        if let place { parts.append(place) }
        return parts.joined(separator: " · ")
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
