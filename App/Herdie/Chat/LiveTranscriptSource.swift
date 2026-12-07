import HerdieCore

/// Reads through whatever requests client is current (it changes on reconnect).
struct LiveTranscriptSource: TranscriptSource {
    let client: @Sendable () async -> HCClient?
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        guard let c = await client() else { throw ActionError.unavailable }
        return try await HCTranscriptSource(client: c).read(path: path, offset: offset, limit: limit)
    }
}
