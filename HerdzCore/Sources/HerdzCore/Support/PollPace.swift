import Foundation
import Synchronization

/// How often a screen or file poll reads, given how it has gone so far. A poll ticks at its base pace and only
/// reads on some ticks: a tick is free (nothing goes over the network), so a user action or a status change can
/// make the very next tick read.
public enum PollPace {
    /// Saving (Low Power Mode, or a cellular or Low Data network): every pace is this many times slower.
    public static let savingFactor = 2
    /// Unchanged reads in a row stretch the gap: 1, 2, then 4 ticks, at most.
    public static let maxIdleStretch = 4
    /// Failed reads in a row: 1, 2, 4, then 5 ticks at most (as before: 2 s, 4 s, 8 s, 10 s on a 2 s pace).
    public static let maxFailureStretch = 5

    /// The ticks to wait after a read before the next one.
    public static func ticks(unchanged: Int, failures: Int, saving: Bool) -> Int {
        let idle = min(1 << min(max(unchanged, 0), 2), maxIdleStretch)
        let failed = min(1 << min(max(failures, 0), 3), maxFailureStretch)
        return max(idle, failed) * (saving ? savingFactor : 1)
    }

    /// The same as one sleep, for loops that don't tick.
    public static func delay(base: Duration, unchanged: Int = 0, failures: Int = 0, saving: Bool = false) -> Duration {
        base * ticks(unchanged: unchanged, failures: failures, saving: saving)
    }
}

/// Process start times by pid, so locating a session again doesn't run `ps` on the Mac each time. A pid's start
/// never changes while the process lives; a reused pid is caught by `forget` (see `locate` in `chatDeps`).
public final class ProcessStartCache: Sendable {
    private let starts = Mutex<[Int32: String]>([:])
    public init() {}

    /// The cached start, else `fetch`'s (cached when non-empty).
    public func start(_ pid: Int32, fetch: @Sendable (Int32) async throws -> String?) async throws -> String? {
        if let known = starts.withLock({ $0[pid] }) { return known }
        let fresh = try await fetch(pid)
        if let fresh, !fresh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            starts.withLock { $0[pid] = fresh }
        }
        return fresh
    }

    /// Drops `pid`'s start. Returns whether one was cached.
    @discardableResult
    public func forget(_ pid: Int32) -> Bool { starts.withLock { $0.removeValue(forKey: pid) != nil } }
}
