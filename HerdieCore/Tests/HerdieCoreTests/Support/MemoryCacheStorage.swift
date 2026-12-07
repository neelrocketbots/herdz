import Foundation
import Synchronization
@testable import HerdieCore

/// `CacheStorage` in memory.
final class MemoryCacheStorage: CacheStorage, Sendable {
    let blobs = Mutex<[String: Data]>([:])
    func data(named name: String) -> Data? { blobs.withLock { $0[name] } }
    func write(_ data: Data, named name: String) { blobs.withLock { $0[name] = data } }
    func remove(named name: String) { _ = blobs.withLock { $0.removeValue(forKey: name) } }
}
