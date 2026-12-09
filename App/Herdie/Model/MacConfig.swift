import Foundation
import HerdieSSH
import Observation

struct MacConfig: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var target: SSHTarget
    var pinnedHostKey: String?
    /// Checking passed for this address. A Mac being set up (onboarding, Add Mac, Edit) is saved unverified: the host
    /// key is pinned mid-handshake, before the Mac accepts the key, so a pin alone doesn't mean it works.
    /// Unverified Macs never become usable and go at the next launch.
    var verified = true

    init(id: UUID, name: String, target: SSHTarget, pinnedHostKey: String?, verified: Bool = true) {
        self.id = id
        self.name = name
        self.target = target
        self.pinnedHostKey = pinnedHostKey
        self.verified = verified
    }

    private enum CodingKeys: String, CodingKey { case id, name, target, pinnedHostKey, verified }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        target = try c.decode(SSHTarget.self, forKey: .target)
        pinnedHostKey = try c.decodeIfPresent(String.self, forKey: .pinnedHostKey)
        // Saved before this flag: a pinned Mac was in use, as before.
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? (pinnedHostKey != nil)
    }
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

    /// Removes a Mac. Another saved Mac, if any, becomes current: a verified one first.
    func remove(id: UUID) {
        macs.removeAll { $0.id == id }
        if currentID == id { currentID = (macs.first(where: \.verified) ?? macs.first)?.id }
        persist()
    }

    /// Checking passed for this Mac.
    func markVerified(id: UUID) {
        guard let i = macs.firstIndex(where: { $0.id == id }), !macs[i].verified else { return }
        macs[i].verified = true
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(macs), forKey: Self.defaultsKey)
        defaults.set(currentID?.uuidString, forKey: Self.currentKey)
    }
}
