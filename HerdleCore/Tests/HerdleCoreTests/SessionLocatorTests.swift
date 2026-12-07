import Testing
@testable import HerdleCore

struct MapFiles: RemoteFileReader {
    let files: [String: String]
    func readText(_ path: String) async throws -> String? { files[path] }
}

@Test func slugMatchesClaudeCode() {
    #expect(SessionLocator.projectSlug("/Users/neel/Dev/herdr-mobile") == "-Users-neel-Dev-herdr-mobile")
    #expect(SessionLocator.projectSlug("/Users/neel/Dev/acme-web/.worktrees/astral-eel-acme-web")
            == "-Users-neel-Dev-acme-web--worktrees-astral-eel-acme-web")
    #expect(SessionLocator.projectSlug("/a/my_dir v2") == "-a-my-dir-v2")
}

@Test func locatesSessionInFirstDir() async throws {
    let files = MapFiles(files: ["/Users/neel/.claude/sessions/1888.json": try Fixture.text("session-1888.json")])
    let ref = try await SessionLocator(configDirs: ["/Users/neel/.claude"], files: files).locate(pid: 1888)
    #expect(ref == SessionRef(
        configDir: "/Users/neel/.claude",
        sessionID: "210665af-e8f2-4775-ac67-42c24faad95a",
        cwd: "/Users/neel/Dev",
        transcriptPath: "/Users/neel/.claude/projects/-Users-neel-Dev/210665af-e8f2-4775-ac67-42c24faad95a.jsonl",
        updatedAt: 1_796_618_234_731
    ))
}

// Review Focus 4: session file in a second config folder.
@Test func locatesSessionInLaterDir() async throws {
    let files = MapFiles(files: ["/Users/neel/.claude3/sessions/1888.json": try Fixture.text("session-1888.json")])
    let locator = SessionLocator(configDirs: ["/Users/neel/.claude", "/Users/neel/.claude2", "/Users/neel/.claude3"], files: files)
    let ref = try await locator.locate(pid: 1888)
    #expect(ref?.configDir == "/Users/neel/.claude3")
    #expect(ref?.transcriptPath.hasPrefix("/Users/neel/.claude3/projects/") == true)
}

@Test func missingOrBrokenSessionIsNil() async throws {
    let files = MapFiles(files: ["/c/sessions/5.json": "{not json"])
    #expect(try await SessionLocator(configDirs: ["/c"], files: files).locate(pid: 5) == nil)
    #expect(try await SessionLocator(configDirs: ["/c"], files: files).locate(pid: 6) == nil)
}

@Test func parsesConfigDirListing() {
    let out = "/Users/neel/.claude3/sessions\n/Users/neel/.claude/sessions\n/Users/neel/.claude2/sessions/\n"
    #expect(SessionLocator.parseConfigDirs(out) == ["/Users/neel/.claude", "/Users/neel/.claude2", "/Users/neel/.claude3"])
}

@Test func hcFileReaderMapsNotFoundToNil() async throws {
    let ch = FakeChannel { req in
        req["params"]?["path"]?.stringValue == "/yes"
            ? reply(req, .object(["first": .int(1), "last": .int(1), "lines": .int(1), "text": .string("hi\n")]))
            : replyError(req, kind: "not_found")
    }
    let client = HCClient(channel: ch)
    await client.start()
    let reader = HCFileReader(client: client)
    #expect(try await reader.readText("/yes") == "hi\n")
    #expect(try await reader.readText("/no") == nil)
}
