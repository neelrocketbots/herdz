import Foundation

/// Follows one session's subagents: lists `subagents/` with one `machine.exec`, reads each meta with
/// `file.read` (finished metas once), and reads the transcripts of the unfinished ones incrementally.
/// Refreshes run one at a time, in order; within one, meta and transcript reads run up to `readWidth` at once.
public actor SubagentTracker {
    /// Which subagent transcripts a refresh reads.
    public enum Tails: Sendable {
        case none
        /// Phase `.running` only: the cheap default for cards and the header.
        case running
        /// Running and quiet, all of them up to `metaBudget` (not `maxTails`): before an approval, every
        /// subagent that could be asking must be read fresh (`ApprovalTarget`).
        case unfinished
    }

    /// Metas read per refresh at most: the newest files, plus any the chat links to.
    public static let metaBudget = 24
    /// Subagent transcripts read per refresh at most, except in `.unfinished` mode (`metaBudget`).
    public static let maxTails = 6
    public static let listTimeout = 10
    /// Meta and transcript reads in flight at once, per refresh.
    public static let readWidth = 6
    /// One refresh, listing and reads together, at most this long (the listing's own limit is `listTimeout`).
    public static let refreshDeadline: Duration = .seconds(20)

    let source: any TranscriptSource
    let runner: any CommandRunner
    let deadline: Duration
    private var directory: String?
    private var metas: [String: SubagentMeta] = [:]
    private var readers: [String: TranscriptReader] = [:]
    private var transcripts: [String: Transcript] = [:]
    private var readAt: [String: Int] = [:]
    /// The last tool-call count per subagent: the listing counts only recently written files.
    private var toolCounts: [String: Int] = [:]
    private var last: Task<SubagentSnapshot, Error>?

    public init(source: any TranscriptSource, runner: any CommandRunner, deadline: Duration = SubagentTracker.refreshDeadline) {
        self.source = source; self.runner = runner; self.deadline = deadline
    }

    /// A refresh that ran past `deadline`: its reads were cancelled.
    public struct TimedOut: Error, Equatable, Sendable {}

    /// `linkedIDs`: agent ids the chat already knows (from `agentId:` result lines); their metas are read too.
    /// Refreshes run in order, each within `deadline`: a read that never returns (a link gone quiet) is cancelled
    /// then, so it can't hold up the later ones. Cancelling the caller cancels its own refresh's reads.
    public func refresh(session: SessionRef, linkedIDs: Set<String> = [], tails: Tails = .running) async throws -> SubagentSnapshot {
        let previous = last
        let deadline = deadline
        let task = Task {
            _ = try? await previous?.value
            try Task.checkCancellation()
            return try await Self.within(deadline) { try await self.perform(session: session, linkedIDs: linkedIDs, tails: tails) }
        }
        last = task
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// `op`'s result, or `TimedOut` once `limit` passes, with `op` cancelled (and waited for: reads end on cancel).
    static func within<T: Sendable>(_ limit: Duration, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await op() }
            group.addTask { try await Task.sleep(for: limit); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else { throw TimedOut() }
            return value
        }
    }

    private func perform(session: SessionRef, linkedIDs: Set<String>, tails: Tails) async throws -> SubagentSnapshot {
        let dir = SubagentPaths.directory(transcriptPath: session.transcriptPath)
        if dir != directory {
            directory = dir; metas = [:]; readers = [:]; transcripts = [:]; readAt = [:]; toolCounts = [:]
        }
        let result = try await runner.run(SubagentPaths.listLine(directory: dir), timeout: Self.listTimeout)
        guard result.code == 0, let listing = SubagentPaths.parseListing(result.stdoutText) else { return .empty }

        let listed = Set(listing.files.map(\.id))
        // For an approval every listed subagent's meta, so an old finished one doesn't count as live
        // forever (finished metas are cached, so this costs once); otherwise the newest and the linked ones.
        var wanted = tails == .unfinished ? listed : Set(listing.files.prefix(Self.metaBudget).map(\.id))
        wanted.formUnion(linkedIDs.intersection(listed))
        let metaIDs = listing.files.map(\.id).filter { wanted.contains($0) && metas[$0]?.finished != true }
        let source = source
        let readMetas = try await Self.bounded(metaIDs) { id in try await Self.readMeta(source: source, directory: dir, id: id) }
        for (id, meta) in readMetas { if let meta { metas[id] = meta } }

        for f in listing.files { if let n = f.toolUses { toolCounts[f.id] = n } }
        var states = listing.files.map { f in
            SubagentState(id: f.id, meta: metas[f.id], modified: f.modified,
                          phase: SubagentPhase.of(meta: metas[f.id], modified: f.modified, now: listing.now), transcript: nil,
                          created: f.created, toolUses: toolCounts[f.id])
        }
        let reading: [String] = switch tails {
        case .none: []
        case .running: states.filter { $0.phase == .running }.map(\.id)
        case .unfinished: states.filter { $0.phase != .done }.map(\.id)
        }
        // A subagent that just finished gets one last read, so its card shows how it ended.
        // Those come first for the cards; together with the rest they stay within `maxTails`. For an
        // approval, the unfinished ones come first and the cap is `metaBudget`: a finishing read left out
        // keeps its reader and happens next refresh.
        let finishing = states.filter { $0.phase == .done && readers[$0.id] != nil }.map(\.id)
        var seen = Set<String>()
        let ordered = tails == .unfinished ? reading + finishing : finishing + reading
        let cap = tails == .unfinished ? Self.metaBudget : Self.maxTails
        let toRead = ordered.filter { seen.insert($0).inserted }.prefix(cap)
        for id in toRead where readers[id] == nil {
            readers[id] = TranscriptReader(source: source, includeSidechain: true)
        }
        let tailReaders = readers
        let read = try await Self.bounded(Array(toRead)) { id in
            let ref = SessionRef(configDir: session.configDir, sessionID: id, cwd: session.cwd,
                                 transcriptPath: SubagentPaths.transcript(directory: dir, id: id), updatedAt: nil)
            return try await tailReaders[id]!.refresh(session: ref)
        }
        for (id, transcript) in read {
            transcripts[id] = transcript
            readAt[id] = Int(listing.now)
        }
        for id in finishing where toRead.contains(id) { readers[id] = nil }
        // Forget subagents that left the listing.
        readers = readers.filter { listed.contains($0.key) }
        transcripts = transcripts.filter { listed.contains($0.key) }
        metas = metas.filter { listed.contains($0.key) }
        readAt = readAt.filter { listed.contains($0.key) }
        toolCounts = toolCounts.filter { listed.contains($0.key) }
        for i in states.indices {
            states[i].transcript = transcripts[states[i].id]
            states[i].transcriptReadAtSec = readAt[states[i].id]
        }
        return SubagentSnapshot(now: listing.now, agents: states)
    }

    /// Runs `op` for each id, at most `readWidth` at once. The first error cancels the rest and is thrown.
    static func bounded<T: Sendable>(_ ids: [String], width: Int = readWidth,
                                     _ op: @escaping @Sendable (String) async throws -> T) async throws -> [String: T] {
        try await withThrowingTaskGroup(of: (String, T).self) { group in
            var results: [String: T] = [:]
            var next = ids.makeIterator()
            for _ in 0..<width {
                guard let id = next.next() else { break }
                group.addTask { (id, try await op(id)) }
            }
            while let (id, value) = try await group.next() {
                results[id] = value
                if let id = next.next() { group.addTask { (id, try await op(id)) } }
            }
            return results
        }
    }

    private static func readMeta(source: any TranscriptSource, directory: String, id: String) async throws -> SubagentMeta? {
        do {
            let r = try await source.read(path: SubagentPaths.meta(directory: directory, id: id), offset: 1, limit: nil)
            return SubagentMeta.parse(r.text)
        } catch let error as HCError where error.kind == "not_found" {
            return nil       // the meta lands just after the transcript; next refresh
        }
    }
}
