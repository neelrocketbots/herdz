import HerdzCore

/// Reads through whatever requests client is current (it changes on reconnect).
struct LiveTranscriptSource: TranscriptSource {
    let client: @Sendable () async -> HCClient?
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        guard let c = await client() else { throw ActionError.offline }
        return try await HCTranscriptSource(client: c).read(path: path, offset: offset, limit: limit)
    }
    func readLarge(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        guard let c = await client() else { throw ActionError.offline }
        return try await HCTranscriptSource(client: c).readLarge(path: path, offset: offset, limit: limit)
    }
}
