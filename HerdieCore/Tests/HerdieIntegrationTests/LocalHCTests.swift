#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

let integrationEnabled = ProcessInfo.processInfo.environment["HERDIE_INTEGRATION"] == "1"

@Suite(.serialized, .enabled(if: integrationEnabled, "set HERDIE_INTEGRATION=1 with Herdr running"))
struct LocalHCTests {
    @Test func probeAgainstRealHerdr() async throws {
        let report = try await ConnectionProbe.run(opener: ProcessHCOpener())
        #expect(HCVersion.isSupported(report.hcVersion))
        #expect(report.terminalCount > 0)
        // Every live Claude agent should resolve to a session file.
        #expect(report.sessionsFound == report.agentCount)
    }

    @Test func transcriptFilesExist() async throws {
        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        let list = try await client.call("terminal.list")
        let agents = (list["terminals"]?.arrayValue ?? []).compactMap { try? $0.decode(Terminal.self) }.filter(\.isClaudeAgent)
        let dirs = try await SessionLocator.discoverConfigDirs(client: client)
        #expect(!dirs.isEmpty)
        let locator = SessionLocator(configDirs: dirs, files: HCFileReader(client: client))
        for agent in agents {
            let pid = try #require(agent.foreground?.pid)
            let ref = try #require(try await locator.locate(pid: pid), "no session for \(agent.address)")
            let head = try await client.call("file.read", ["path": .string(ref.transcriptPath), "limit": .int(1)], as: FileReadResult.self)
            #expect(head.lines > 0, "empty transcript \(ref.transcriptPath)")
        }
        await client.close()
    }

    @Test func readsALiveTranscript() async throws {
        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        let list = try await client.call("terminal.list")
        let agents = (list["terminals"]?.arrayValue ?? []).compactMap { try? $0.decode(Terminal.self) }.filter(\.isClaudeAgent)
        let claude = try #require(agents.first)
        let pid = try #require(claude.foreground?.pid)
        let dirs = try await SessionLocator.discoverConfigDirs(client: client)
        let ref = try #require(try await SessionLocator(configDirs: dirs, files: HCFileReader(client: client)).locate(pid: pid))
        let reader = TranscriptReader(source: HCTranscriptSource(client: client))
        let t = try await reader.refresh(session: ref)
        #expect(!t.items.isEmpty)
        await client.close()
    }

    @MainActor
    @Test func controllerConnectsLocally() async throws {
        let store = HerdrStore()
        let c = ConnectionController(store: store, makeOpener: { ProcessHCOpener() }, mapError: ConnectionError.from)
        c.connect()
        for _ in 0..<500 where c.state != .connected { try await Task.sleep(for: .milliseconds(10)) }
        #expect(c.state == .connected)
        #expect(!store.terminals.isEmpty)
        #expect(!store.layout.spaces.isEmpty)
        await c.disconnect()
    }
}
#endif
