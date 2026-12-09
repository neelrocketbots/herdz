import Foundation

/// Named blobs for `TranscriptCache`. Failures are not errors to the caller: the cache is best effort.
public protocol CacheStorage: Sendable {
    func data(named name: String) -> Data?
    func write(_ data: Data, named name: String)
    func remove(named name: String)
}

/// Files in one directory (the app uses Library/Caches/Transcripts).
public struct DirectoryCacheStorage: CacheStorage {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    /// `Library/Caches/<folder>`: iOS may purge it, which only costs a slower open.
    public static func caches(folder: String = "Transcripts") -> DirectoryCacheStorage {
        DirectoryCacheStorage(directory: URL.cachesDirectory.appending(path: folder, directoryHint: .isDirectory))
    }

    public func data(named name: String) -> Data? { try? Data(contentsOf: url(name)) }

    public func write(_ data: Data, named name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func remove(named name: String) { try? FileManager.default.removeItem(at: url(name)) }

    private func url(_ name: String) -> URL { directory.appending(path: name, directoryHint: .notDirectory) }
}

/// Saved transcript snapshots, one per session id: about `maxBytes` each, the `maxSessions` most recently used.
public actor TranscriptCache {
    public static let defaultMaxBytes = 2 * 1024 * 1024
    public static let defaultMaxSessions = 20
    static let indexName = "index.json"

    let storage: any CacheStorage
    let maxBytes: Int
    let maxSessions: Int
    /// Session ids, most recently used first. Loaded from storage on first use.
    private var order: [String]?

    public init(storage: any CacheStorage, maxBytes: Int = TranscriptCache.defaultMaxBytes,
                maxSessions: Int = TranscriptCache.defaultMaxSessions) {
        self.storage = storage; self.maxBytes = maxBytes; self.maxSessions = maxSessions
    }

    /// The saved snapshot for this session and file, or nil. A mismatched or unreadable entry is dropped.
    public func load(sessionID: String, transcriptPath: String) -> TranscriptSnapshot? {
        let name = Self.fileName(for: sessionID)
        guard let data = storage.data(named: name) else { return nil }
        guard let snapshot = try? JSONDecoder().decode(TranscriptSnapshot.self, from: data),
              snapshot.version == TranscriptSnapshot.currentVersion,
              snapshot.sessionID == sessionID, snapshot.transcriptPath == transcriptPath else {
            remove(sessionID: sessionID)
            return nil
        }
        touch(sessionID)
        return snapshot
    }

    /// Saves the newest part of `snapshot` that fits `maxBytes`, then evicts the least recently used sessions.
    public func save(_ snapshot: TranscriptSnapshot) {
        guard let trimmed = snapshot.trimmed(toBytes: maxBytes), let data = try? JSONEncoder().encode(trimmed) else {
            remove(sessionID: snapshot.sessionID)
            return
        }
        storage.write(data, named: Self.fileName(for: snapshot.sessionID))
        touch(snapshot.sessionID)
    }

    public func remove(sessionID: String) {
        storage.remove(named: Self.fileName(for: sessionID))
        var ids = loadOrder()
        ids.removeAll { $0 == sessionID }
        saveOrder(ids)
    }

    /// Drops every saved snapshot (the Mac changed: its sessions are not this Mac's).
    public func clear() {
        for id in loadOrder() { storage.remove(named: Self.fileName(for: id)) }
        saveOrder([])
    }

    /// Session ids may hold any characters; the file name is a stable hash.
    static func fileName(for sessionID: String) -> String { "s-" + TranscriptParser.fnv1a64Hex(sessionID) + ".json" }

    private func touch(_ sessionID: String) {
        var ids = loadOrder()
        ids.removeAll { $0 == sessionID }
        ids.insert(sessionID, at: 0)
        for evicted in ids.dropFirst(maxSessions) { storage.remove(named: Self.fileName(for: evicted)) }
        saveOrder(Array(ids.prefix(maxSessions)))
    }

    private func loadOrder() -> [String] {
        if let order { return order }
        let loaded = storage.data(named: Self.indexName).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        order = loaded
        return loaded
    }

    private func saveOrder(_ ids: [String]) {
        order = ids
        if let data = try? JSONEncoder().encode(ids) { storage.write(data, named: Self.indexName) }
    }
}
