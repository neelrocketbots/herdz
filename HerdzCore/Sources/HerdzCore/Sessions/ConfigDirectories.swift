import Foundation
import Synchronization

/// The Mac's Claude config dirs (`~/.claude*`), found by `SessionLocator.discoverConfigDirs` and found again on
/// demand. Unknown (`known == nil`: discovery failed) is not none (`[]`): unknown throws a short error rather than
/// reading as "no session". Discovery runs at most once per `retryInterval`.
public final class ConfigDirectories: Sendable {
    public static let retryInterval: Duration = .seconds(30)
    public static let failedMessage = "Couldn't find Claude's folders."

    private struct State {
        var dirs: [String]?
        var attemptedAt: ContinuousClock.Instant?
    }
    private let state: Mutex<State>
    private let discover: @Sendable () async throws -> [String]
    private let now: @Sendable () -> ContinuousClock.Instant

    /// `known`: what discovery found (nil: it failed). `attemptedAt`: when it ran (nil: may run at once).
    public init(
        known: [String]?, attemptedAt: ContinuousClock.Instant? = nil,
        discover: @escaping @Sendable () async throws -> [String],
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        state = Mutex(State(dirs: known, attemptedAt: attemptedAt))
        self.discover = discover
        self.now = now
    }

    public var known: [String]? { state.withLock { $0.dirs } }

    /// Claims a discovery if none ran within `retryInterval`.
    private func claimAttempt() -> Bool {
        let t = now()
        return state.withLock { s in
            if let last = s.attemptedAt, t - last < Self.retryInterval { return false }
            s.attemptedAt = t
            return true
        }
    }

    /// Discovers again if allowed. Returns the dirs found, or nil (not allowed, or it failed: what was known stays).
    private func rediscover() async throws -> [String]? {
        guard claimAttempt() else { return nil }
        do {
            let found = try await discover()
            state.withLock { $0.dirs = found }
            return found
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    /// The dirs to search. None or unknown: discovers again first (if allowed). Still unknown: throws.
    public func current() async throws -> [String] {
        if let dirs = known, !dirs.isEmpty { return dirs }
        if let found = try await rediscover() { return found }
        guard let dirs = known else { throw ActionError.other(Self.failedMessage) }
        return dirs
    }

    /// Finds `pid`'s session. Not found: looks for new config dirs (one may have appeared since connecting) and
    /// tries those.
    public func locate(
        pid: Int32, files: any RemoteFileReader, processStart: SessionLocator.ProcessStart? = nil
    ) async throws -> SessionRef? {
        let dirs = try await current()
        if let ref = try await SessionLocator(configDirs: dirs, files: files, processStart: processStart).locate(pid: pid) { return ref }
        guard let fresh = try await rediscover(), fresh != dirs else { return nil }
        return try await SessionLocator(configDirs: fresh, files: files, processStart: processStart).locate(pid: pid)
    }
}
