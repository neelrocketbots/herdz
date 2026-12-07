import HerdieCore

/// Runs through whatever requests client is current (it changes on reconnect).
struct LiveCommandRunner: CommandRunner {
    let client: @Sendable () async -> HCClient?
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        guard let c = await client() else { throw ActionError.unavailable }
        return try await HCCommandRunner(client: c).run(line, timeout: timeout)
    }
}
