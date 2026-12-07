/// Least-recently-used order for a small cache: the most recent key first, at most `capacity` keys.
public struct RecentKeys<Key: Hashable & Sendable>: Sendable {
    public let capacity: Int
    /// Most recent first.
    public private(set) var keys: [Key] = []

    public init(capacity: Int) { self.capacity = max(1, capacity) }

    /// Marks `key` as just used. Returns the keys pushed out, oldest last.
    @discardableResult
    public mutating func touch(_ key: Key) -> [Key] {
        keys.removeAll { $0 == key }
        keys.insert(key, at: 0)
        guard keys.count > capacity else { return [] }
        let evicted = Array(keys[capacity...])
        keys.removeLast(keys.count - capacity)
        return evicted
    }

    /// Keeps only the `count` most recent keys. Returns the rest.
    @discardableResult
    public mutating func keep(_ count: Int) -> [Key] {
        guard keys.count > count else { return [] }
        let evicted = Array(keys[max(0, count)...])
        keys.removeLast(keys.count - max(0, count))
        return evicted
    }

    public mutating func removeAll() { keys.removeAll() }
}
