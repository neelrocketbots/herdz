public struct ProbeReport: Equatable, Sendable {
    public var hcVersion: String
    public var terminalCount: Int
    public var agentCount: Int
    public var sessionsFound: Int
}

/// One-shot check for onboarding: hello, list terminals, find session files. Uses a single channel.
public enum ConnectionProbe {
    public static func run(opener: any HCChannelOpener) async throws -> ProbeReport {
        let client = HCClient(channel: try await opener.openChannel())
        await client.start()
        defer { Task { await client.close() } }

        let hello = try await client.call("hello", as: HelloResult.self)
        guard HCVersion.isSupported(hello.version) else { throw ConnectionError.hcTooOld(hello.version) }

        let list = try await client.call("terminal.list")
        let terminals = (list["terminals"]?.arrayValue ?? []).compactMap { try? $0.decode(Terminal.self) }
        let agents = terminals.filter(\.isClaudeAgent)

        let dirs = (try? await SessionLocator.discoverConfigDirs(client: client)) ?? []
        let locator = SessionLocator(configDirs: dirs, files: HCFileReader(client: client))
        var found = 0
        for agent in agents {
            if let pid = agent.foreground?.pid, (try? await locator.locate(pid: pid)) != nil { found += 1 }
        }
        return ProbeReport(hcVersion: hello.version, terminalCount: terminals.count, agentCount: agents.count, sessionsFound: found)
    }
}
