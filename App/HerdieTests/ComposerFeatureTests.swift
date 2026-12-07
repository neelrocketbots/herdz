import Testing
import Foundation
import Synchronization
@testable import Herdie
@testable import HerdieCore

@MainActor @Test func slashListFiltersAsYouType() async throws {
    let model = try composerModel(mac: FakeMac())
    #expect(model.slashMatches.isEmpty)
    model.draft = "/"
    #expect(model.slashMatches.count == min(50, BuiltinCommands.all.count))
    model.draft = "/cos"
    #expect(model.slashMatches.first?.name == "cost")
    model.draft = "/cost "
    #expect(model.slashMatches.isEmpty)
}

@MainActor @Test func pickingFillsTheDraft() async throws {
    let model = try composerModel(mac: FakeMac())
    model.draft = "/mo"
    model.pickCommand(model.slashMatches[0])
    #expect(model.draft == "/model ")
}

@MainActor @Test func customCommandsArriveFromTheCatalog() async throws {
    let runner = FakeRunner()      // answers code 3: the catalog falls back to built-ins
    let model = try composerModel(mac: FakeMac(), catalog: SlashCatalog(runner: runner))
    await model.refresh()          // locates the session (cwd /r, config dir /c)
    await model.loadCommands()
    #expect(model.commands == BuiltinCommands.all)
    #expect(runner.lines.withLock { $0.count } == 1)
    #expect(runner.lines.withLock { $0[0] }.contains("/r/.claude/commands"))
    #expect(runner.lines.withLock { $0[0] }.contains("/c/commands"))
}

private let recordedImageLine = #"{"type":"user","uuid":"f244d798-0afb-44cf-b936-58f04d41b1c9","imagePasteIds":[1],"message":{"role":"user","content":[{"type":"text","text":"[Image #1]look"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAb0lEQVR4nO3PAQkAAAyEwO9feoshgnABdLep8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3I8QUNyPEFDcjxBQ3IPanc8OLDQitxAAAAAElFTkSuQmCC"}}]}}"#

@MainActor @Test func sendUploadsThenSendsTextWithPaths() async throws {
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, text in sent.withLock { $0.append(text) } })
    model.attach(.init(id: UUID(), data: Data([1]), format: .png, thumbnail: Data()))
    model.draft = "what's this?"
    await model.send()
    #expect(mac.puts.withLock { $0.count } == 1)
    #expect(sent.withLock { $0 }.first?.hasPrefix("what's this?\n\n/Users/n/.hc/put/herdie-") == true)
    #expect(model.attachments.isEmpty)
    #expect(model.pendingItems.first?.images == 1)
    #expect(model.pendingItems.first?.text == "what's this?")
}

@MainActor @Test func imageOnlySendIsAllowed() async throws {
    let model = try composerModel(mac: FakeMac([claudeScreen("")]))
    model.attach(.init(id: UUID(), data: Data([1]), format: .jpeg, thumbnail: Data()))
    await model.send()
    #expect(model.pendingItems.count == 1)
}

@MainActor @Test func failedUploadKeepsDraftAndImages() async throws {
    var deps = FakeMac([claudeScreen("")]).deps()
    deps.put = { _, _, _ in throw ActionError.offline }
    let model = try composerModel(composer: deps)
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    model.draft = "look"
    await model.send()
    #expect(model.draft == "look")
    #expect(model.attachments == [a])
    #expect(model.pendingItems.isEmpty)
    #expect(model.error == ActionError.offline.message)
}

@MainActor @Test func pendingImageSendResolvesOnPlaceholderRecord() async throws {
    // The recorded shape (Task 0): placeholder first, no separator, path gone, base64 image block.
    let (model, src, path) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]))
    model.attach(.init(id: UUID(), data: Data([1]), format: .png, thumbnail: Data()))
    model.draft = "look"
    await model.send()
    #expect(model.pendingItems.count == 1)
    src.set(path, recordedImageLine + "\n")
    await model.refresh()
    #expect(model.pendingItems.isEmpty)
}

@MainActor @Test func atMostFourImages() async throws {
    let model = try composerModel(mac: FakeMac())
    for _ in 0..<6 { model.attach(.init(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())) }
    #expect(model.attachments.count == ImageUploadPolicy.maxImages)
}

@MainActor @Test func removingAnImageDropsIt() async throws {
    let model = try composerModel(mac: FakeMac())
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    model.removeAttachment(a.id)
    #expect(model.attachments.isEmpty)
}

@MainActor @Test func tooLargeImageSetsErrorAndKeepsDraft() async throws {
    let model = try composerModel(mac: FakeMac())
    model.draft = "keep"
    await model.addImage(Data([0, 1, 2]))   // not an image
    #expect(model.error == "Image too large.")
    #expect(model.draft == "keep")
    #expect(model.attachments.isEmpty)
}

@Test func encoderFitsAndThumbnails() async throws {
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
    let a = try #require(await ImageAttachmentEncoder.make(from: png))
    #expect(a.format == .png)
    #expect(!a.thumbnail.isEmpty)
    #expect(a.name.hasSuffix(".png"))
    #expect(await ImageAttachmentEncoder.make(from: Data([9, 9])) == nil)
}

@MainActor @Test func sendModeCountsAttachments() {
    #expect(SendStopButton.mode(sending: false, draft: "", working: false, hasAttachments: true) == .send)
    #expect(SendStopButton.mode(sending: false, draft: "", working: true, hasAttachments: true) == .send)
    #expect(SendStopButton.mode(sending: false, draft: "", working: true) == .stop)
}
