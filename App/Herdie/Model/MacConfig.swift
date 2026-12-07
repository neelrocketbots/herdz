import Foundation
import HerdieSSH
import Observation

struct MacConfig: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var target: SSHTarget
    var pinnedHostKey: String?
}

@MainActor
@Observable
final class MacConfigStore {
    static let defaultsKey = "herdie.macs"
    static let currentKey = "herdie.currentMac"
    private(set) var macs: [MacConfig] = []
    private(set) var currentID: UUID?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([MacConfig].self, from: data) {
            macs = saved
        }
        currentID = defaults.string(forKey: Self.currentKey).flatMap(UUID.init) ?? macs.first?.id
    }

    var current: MacConfig? { macs.first { $0.id == currentID } }

    /// Saves a Mac. `makeCurrent: false` keeps the one in use (Settings › Add Mac, until the user switches).
    func add(_ mac: MacConfig, makeCurrent: Bool = true) {
        macs.append(mac)
        if makeCurrent || currentID == nil { currentID = mac.id }
        persist()
    }

    func select(_ id: UUID) {
        guard macs.contains(where: { $0.id == id }) else { return }
        currentID = id
        persist()
    }

    func update(_ mac: MacConfig) {
        guard let i = macs.firstIndex(where: { $0.id == mac.id }) else { return add(mac) }
        macs[i] = mac
        persist()
    }

    /// Pins `key` as this Mac's host key. Only after the user confirmed the new fingerprint.
    func repin(id: UUID, key: String) {
        guard let i = macs.firstIndex(where: { $0.id == id }) else { return }
        macs[i].pinnedHostKey = key
        persist()
    }

    /// Removes a Mac. Another saved Mac, if any, becomes current: a trusted one first (a half-added one has no host key).
    func remove(id: UUID) {
        macs.removeAll { $0.id == id }
        if currentID == id { currentID = (macs.first { $0.pinnedHostKey != nil } ?? macs.first)?.id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(macs), forKey: Self.defaultsKey)
        defaults.set(currentID?.uuidString, forKey: Self.currentKey)
    }
}
