import Foundation
import Testing
@testable import HerdieCore

/// A 1×1 PNG.
private let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
private let uuid = "0a1b2c3d-4e5f-6789-abcd-ef0123456789"

private func line(uuid: String = uuid, blocks: String) -> String {
    #"{"type":"user","uuid":"\#(uuid)","parentUuid":null,"message":{"role":"user","content":[\#(blocks)]},"imagePasteIds":[1,2]}"#
}
private func image(_ media: String = "image/png", data: String = png) -> String {
    #"{"type":"image","source":{"type":"base64","media_type":"\#(media)","data":"\#(data)"}}"#
}

@Test func extractsImageBlocksInOrder() {
    let l = line(blocks: #"{"type":"text","text":"[Image #1] [Image #2] look"},"# + image("image/png") + "," + image("image/jpeg"))
    let blocks = PastedImages.blocks(line: l, uuid: uuid)
    #expect(blocks.map(\.mediaType) == ["image/png", "image/jpeg"])
    #expect(blocks.allSatisfy { $0.data == Data(base64Encoded: png) })
}

@Test func ignoresNonBase64Sources() {
    let url = #"{"type":"image","source":{"type":"url","url":"https://example.com/a.png"}}"#
    let empty = #"{"type":"image","source":{}}"#
    #expect(PastedImages.blocks(line: line(blocks: url + "," + empty + "," + image()), uuid: uuid).count == 1)
}

@Test func truncatedOrGarbledLineGivesNothing() {
    let l = line(blocks: image())
    #expect(PastedImages.blocks(line: String(l.prefix(l.count / 2)), uuid: uuid).isEmpty)
    #expect(PastedImages.blocks(line: "not json", uuid: uuid).isEmpty)
    #expect(PastedImages.blocks(line: "", uuid: uuid).isEmpty)
    #expect(PastedImages.blocks(line: line(blocks: image(data: "@@not base64@@")), uuid: uuid).isEmpty)
}

@Test func anotherRecordsLineGivesNothing() {
    // grep matched a different record (the file changed): its images are not this message's.
    let other = line(uuid: "ffffffff-4e5f-6789-abcd-ef0123456789", blocks: image())
    #expect(PastedImages.blocks(line: other, uuid: uuid).isEmpty)
}

@Test func stripsImagePlaceholders() {
    #expect(PastedImages.stripPlaceholders("[Image #13]") == "")
    #expect(PastedImages.stripPlaceholders("[Image #1] [Image #2] look") == "look")
    #expect(PastedImages.stripPlaceholders("see [Image #3] here\nand [Image #4]") == "see here\nand")
    #expect(PastedImages.stripPlaceholders("[Image] and [Image #x] stay") == "[Image] and [Image #x] stay")
}

@Test func uuidValidation() {
    #expect(PastedImages.isUUID(uuid))
    #expect(PastedImages.isUUID(uuid.uppercased()))
    #expect(!PastedImages.isUUID("u1"))
    #expect(!PastedImages.isUUID("noid-abc"))
    #expect(!PastedImages.isUUID(uuid + "a"))
    #expect(!PastedImages.isUUID("0a1b2c3d-4e5f-6789-abcd-ef012345678'"))
    #expect(!PastedImages.isUUID("0a1b2c3d-4e5f-6789-abcd-ef012345;rm -"))
    #expect(!PastedImages.isUUID(""))
}

@Test func parserStripsPlaceholdersOnlyWhenTheRecordHasImages() {
    let withImage = line(blocks: #"{"type":"text","text":"[Image #13]"},"# + image())
    #expect(TranscriptParser.parse(line: withImage) == [.user(uuid: uuid, text: "", imageCount: 1)])
    let textOnly = line(blocks: #"{"type":"text","text":"[Image #13] typed by hand"}"#)
    #expect(TranscriptParser.parse(line: textOnly) == [.user(uuid: uuid, text: "[Image #13] typed by hand", imageCount: 0)])
}

@Test func fetcherReadsTheRecordByUUID() async throws {
    let l = line(blocks: image() + "," + image("image/jpeg"))
    let r = FakeRunner { _ in ExecResult(code: 0, stdout: Data((l + "\n").utf8)) }
    let blocks = try await PastedImageFetcher(runner: r).blocks(uuid: uuid, path: "/Users/me/.claude/projects/x/s 1.jsonl")
    #expect(blocks.count == 2)
    let ran = r.lines.withLock { $0 }
    #expect(ran == [#"grep -m1 -F -- '"uuid":"\#(uuid)"' '/Users/me/.claude/projects/x/s 1.jsonl'"#])
}

@Test func fetcherRefusesBadUUIDsWithoutRunning() async {
    let r = FakeRunner { _ in ExecResult(code: 0, stdout: Data()) }
    await #expect(throws: PastedImages.LoadError.self) { try await PastedImageFetcher(runner: r).blocks(uuid: "x'; rm -rf ~", path: "/a") }
    #expect(r.lines.withLock { $0.isEmpty })
}

@Test func fetcherFailsOnTruncatedMissingOrEmpty() async {
    let l = line(blocks: image())
    let truncated = FakeRunner { _ in ExecResult(code: 0, stdout: Data(l.utf8), truncated: true) }
    await #expect(throws: PastedImages.LoadError.self) { try await PastedImageFetcher(runner: truncated).blocks(uuid: uuid, path: "/a") }
    let missing = FakeRunner { _ in ExecResult(code: 1, stdout: Data()) }
    await #expect(throws: PastedImages.LoadError.self) { try await PastedImageFetcher(runner: missing).blocks(uuid: uuid, path: "/a") }
    let timedOut = FakeRunner { _ in ExecResult(code: nil, stdout: Data(l.utf8), timedOut: true) }
    await #expect(throws: PastedImages.LoadError.self) { try await PastedImageFetcher(runner: timedOut).blocks(uuid: uuid, path: "/a") }
    let noImages = FakeRunner { _ in ExecResult(code: 0, stdout: Data(line(blocks: #"{"type":"text","text":"hi"}"#).utf8)) }
    await #expect(throws: PastedImages.LoadError.self) { try await PastedImageFetcher(runner: noImages).blocks(uuid: uuid, path: "/a") }
}

@Test func fetcherQuotesAwkwardPaths() async throws {
    let r = FakeRunner { _ in ExecResult(code: 1, stdout: Data()) }
    _ = try? await PastedImageFetcher(runner: r).blocks(uuid: uuid, path: #"/Users/o'brien/x\y.jsonl"#)
    let ran = r.lines.withLock { $0 }
    #expect(ran == [#"grep -m1 -F -- '"uuid":"\#(uuid)"' '/Users/o'\''brien/x'\\'y.jsonl'"#])
}

@Test func imageCountCountsOnlyBase64Images() {
    let url = #"{"type":"image","source":{"type":"url","url":"https://example.com/a.png"}}"#
    let l = line(blocks: #"{"type":"text","text":"[Image #1] [Image #2] two"},"# + url + "," + image() + "," + image("image/jpeg"))
    #expect(TranscriptParser.parse(line: l) == [.user(uuid: uuid, text: "two", imageCount: 2)])
    // The chips and the loaded blocks line up.
    #expect(PastedImages.blocks(line: l, uuid: uuid).count == 2)
    let onlyURL = line(blocks: #"{"type":"text","text":"hi"},"# + url)
    #expect(TranscriptParser.parse(line: onlyURL) == [.user(uuid: uuid, text: "hi", imageCount: 0)])
}
