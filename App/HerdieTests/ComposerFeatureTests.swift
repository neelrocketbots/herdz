import Testing
import Foundation
import Synchronization
import ImageIO
import UniformTypeIdentifiers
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
    let a = ComposerAttachment(id: UUID(), data: Data([1, 2, 3]), format: .png, thumbnail: Data())
    model.attach(a)
    model.draft = "what's this?"
    await model.send()
    #expect(mac.puts.withLock { $0.count } == 1)
    #expect(sent.withLock { $0 } == ["what's this?\n\n/Users/n/.hc/put/\(a.name)"])
    #expect(mac.puts.withLock { $0 } == [a.name])
    #expect(mac.putData.withLock { $0 } == [Data([1, 2, 3])])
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

@MainActor @Test func unreadableImageSetsErrorAndKeepsDraft() async throws {
    let model = try composerModel(mac: FakeMac())
    model.draft = "keep"
    await model.addImage(Data([0, 1, 2]))   // not an image
    #expect(model.error == "Couldn't read image.")
    #expect(model.draft == "keep")
    #expect(model.attachments.isEmpty)
}

@Test func encoderFitsAndThumbnails() async throws {
    let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
    let a = try await ImageAttachmentEncoder.make(from: png).get()
    #expect(a.format == .png)
    #expect(!a.thumbnail.isEmpty)
    #expect(a.name.hasSuffix(".png"))
    if case .success = await ImageAttachmentEncoder.make(from: Data([9, 9])) { Issue.record("expected failure") }
}

@MainActor @Test func sendModeCountsAttachments() {
    #expect(SendStopButton.mode(sending: false, draft: "", working: false, hasAttachments: true) == .send)
    #expect(SendStopButton.mode(sending: false, draft: "", working: true, hasAttachments: true) == .send)
    #expect(SendStopButton.mode(sending: false, draft: "", working: true) == .stop)
}

/// A flat PNG of the given stored size with an EXIF orientation.
private func orientedPNG(width: Int, height: Int, orientation: Int) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(ctx.makeImage())
    let out = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
    return out as Data
}

private func pixelSize(_ data: Data) throws -> (Int, Int) {
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    return (img.width, img.height)
}

@Test func encoderDownscalesAndAppliesOrientation() async throws {
    // Stored 3000x1000, orientation 6 (rotated): shown as 1000x3000, so it scales to 666x2000.
    let rotated = try orientedPNG(width: 3000, height: 1000, orientation: 6)
    let a = try await ImageAttachmentEncoder.make(from: rotated).get()
    let (w, h) = try pixelSize(a.data)
    #expect(h == 2000 && abs(w - 666) <= 1, "\(w)x\(h)")
    let (tw, th) = try pixelSize(a.thumbnail)
    #expect(th == 160 && tw < th)
    // Orientation 1 keeps the stored shape: 2000x666.
    let plain = try await ImageAttachmentEncoder.make(from: try orientedPNG(width: 3000, height: 1000, orientation: 1)).get()
    let (pw, ph) = try pixelSize(plain.data)
    #expect(pw == 2000 && abs(ph - 666) <= 1, "\(pw)x\(ph)")
}

@MainActor @Test func failedSendAfterUploadRestoresImages() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try composerModel(mac: mac, send: { _, _ in throw ActionError.offline })
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    model.draft = "look"
    await model.send()
    #expect(mac.puts.withLock { $0.count } == 1)
    #expect(model.attachments == [a])
    #expect(model.draft == "look")
    #expect(model.pendingItems.isEmpty)
}

private final class ModelBox: @unchecked Sendable { var model: ChatModel? }

@MainActor @Test func failedSendKeepsWhatWasTypedMeanwhile() async throws {
    let box = ModelBox()
    var deps = FakeMac([claudeScreen("")]).deps()
    deps.put = { _, name, _ in
        await MainActor.run {   // the user types and attaches during the upload
            box.model?.draft = "new"
            box.model?.attach(.init(id: UUID(), data: Data([2]), format: .png, thumbnail: Data()))
        }
        throw ActionError.offline
    }
    let model = try composerModel(composer: deps)
    box.model = model
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    model.draft = "old"
    await model.send()
    #expect(model.draft == "new")
    #expect(model.attachments.count == 2)
    #expect(model.attachments.first == a)
}

@MainActor @Test func addImageLeavesTheDraftAlone() async throws {
    let model = try composerModel(mac: FakeMac())
    model.draft = "typed"
    let png = try orientedPNG(width: 40, height: 20, orientation: 1)
    await model.addImage(png)
    #expect(model.draft == "typed")
    #expect(model.attachments.count == 1)
}
