/// Most-recently-used keys, capped at `capacity`. Pinned keys (`pinned` returns true) are never pushed out:
/// the list may run over capacity rather than lose one.
public struct RecentKeys<Key: Hashable & Sendable>: Sendable {
    public let capacity: Int
    /// Most recent first.
    public private(set) var keys: [Key] = []

    public init(capacity: Int) { self.capacity = max(1, capacity) }

    /// Marks `key` as just used. Returns the keys pushed out, oldest last.
    @discardableResult
    public mutating func touch(_ key: Key, pinned: (Key) -> Bool = { _ in false }) -> [Key] {
        keys.removeAll { $0 == key }
        keys.insert(key, at: 0)
        return keep(capacity) { $0 == key || pinned($0) }        // never the key just used
    }

    /// Keeps at most `count` keys, the most recent, by dropping the oldest unpinned ones. Returns those dropped,
    /// most recent first. Pinned keys stay, even past `count`.
    @discardableResult
    public mutating func keep(_ count: Int, pinned: (Key) -> Bool = { _ in false }) -> [Key] {
        var excess = keys.count - max(0, count)
        guard excess > 0 else { return [] }
        var evicted: [Key] = []
        for i in keys.indices.reversed() where excess > 0 && !pinned(keys[i]) {
            evicted.insert(keys.remove(at: i), at: 0)
            excess -= 1
        }
        return evicted
    }

    public mutating func removeAll() { keys.removeAll() }
}
