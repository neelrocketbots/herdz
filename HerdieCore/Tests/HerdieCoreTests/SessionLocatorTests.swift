import Testing
@testable import HerdieCore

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

private func sessionJSON(pid: Int32, id: String, procStart: String? = nil, startedAt: Int64? = nil, updatedAt: Int64? = nil) -> String {
    var o: [String: JSONValue] = ["pid": .int(Int64(pid)), "sessionId": .string(id), "cwd": .string("/r")]
    if let procStart { o["procStart"] = .string(procStart) }
    if let startedAt { o["startedAt"] = .int(startedAt) }
    if let updatedAt { o["updatedAt"] = .int(updatedAt) }
    return try! JSONValue.object(o).serialized()
}

/// `ps -o lstart=` for pid 7, in UTC: the running process started then.
private let running = "Wed Dec  9 03:09:40 2026"
/// 2026-12-09 03:09:40 UTC in ms.
private let runningMs: Int64 = 1_796_785_780_000

@Test func newestSessionWinsAcrossConfigDirs() async throws {
    // A crashed claude left /a's file; the live one (same pid) wrote /b's later.
    let files = MapFiles(files: [
        "/a/sessions/7.json": sessionJSON(pid: 7, id: "old", updatedAt: 100),
        "/b/sessions/7.json": sessionJSON(pid: 7, id: "new", updatedAt: 200),
    ])
    #expect(try await SessionLocator(configDirs: ["/a", "/b"], files: files).locate(pid: 7)?.sessionID == "new")
    let swapped = MapFiles(files: [
        "/a/sessions/7.json": sessionJSON(pid: 7, id: "new", updatedAt: 200),
        "/b/sessions/7.json": sessionJSON(pid: 7, id: "old", updatedAt: 100),
    ])
    #expect(try await SessionLocator(configDirs: ["/a", "/b"], files: swapped).locate(pid: 7)?.sessionID == "new")
}

@Test func aFileForAnotherProcessStartIsStale() async throws {
    // pid 7 was reused: /a's file is from a process that started another time.
    let files = MapFiles(files: [
        "/a/sessions/7.json": sessionJSON(pid: 7, id: "stale", procStart: "Mon Dec  7 09:00:00 2026", updatedAt: 900),
        "/b/sessions/7.json": sessionJSON(pid: 7, id: "live", procStart: running, updatedAt: 100),
    ])
    let locator = SessionLocator(configDirs: ["/a", "/b"], files: files, processStart: { _ in running + "    \n" })
    #expect(try await locator.locate(pid: 7)?.sessionID == "live")
    let onlyStale = MapFiles(files: ["/a/sessions/7.json": sessionJSON(pid: 7, id: "stale", procStart: "Mon Dec  7 09:00:00 2026")])
    #expect(try await SessionLocator(configDirs: ["/a"], files: onlyStale, processStart: { _ in running }).locate(pid: 7) == nil)
}

@Test func withoutProcStartAFileStartedBeforeTheProcessIsStale() async throws {
    let files = MapFiles(files: [
        "/a/sessions/7.json": sessionJSON(pid: 7, id: "stale", startedAt: runningMs - 86_400_000, updatedAt: 900),
        "/b/sessions/7.json": sessionJSON(pid: 7, id: "live", startedAt: runningMs + 1_500, updatedAt: 100),
    ])
    let locator = SessionLocator(configDirs: ["/a", "/b"], files: files, processStart: { _ in running })
    #expect(try await locator.locate(pid: 7)?.sessionID == "live")
}

@Test func aFileNamingAnotherPidIsIgnored() async throws {
    let files = MapFiles(files: ["/a/sessions/7.json": sessionJSON(pid: 8, id: "x")])
    #expect(try await SessionLocator(configDirs: ["/a"], files: files).locate(pid: 7) == nil)
}

@Test func anUncheckableStartKeepsTheFiles() async throws {
    // The process start couldn't be read: nothing to compare, so the newest file still wins.
    let files = MapFiles(files: ["/a/sessions/7.json": sessionJSON(pid: 7, id: "s", procStart: "Mon Dec  7 09:00:00 2026")])
    struct Boom: Error {}
    #expect(try await SessionLocator(configDirs: ["/a"], files: files, processStart: { _ in throw Boom() }).locate(pid: 7)?.sessionID == "s")
    #expect(try await SessionLocator(configDirs: ["/a"], files: files, processStart: { _ in "" }).locate(pid: 7)?.sessionID == "s")
}

@Test func processStartAsksPsInUTC() {
    #expect(SessionLocator.processStartLine(pid: 42) == "TZ=UTC LC_ALL=C ps -o lstart= -p 42")
}
