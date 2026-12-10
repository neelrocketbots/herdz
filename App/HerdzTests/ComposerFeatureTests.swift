import Testing
import Foundation
import Synchronization
import ImageIO
import UniformTypeIdentifiers
@testable import Herdz
@testable import HerdzCore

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
    let (model, src, path, _) = try composerModelWithTranscript(mac: FakeMac([claudeScreen("")]))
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
    #expect(TrailingButton.mode(sending: false, draft: "", hasAttachments: true) == .send)
    #expect(TrailingButton.mode(sending: false, draft: "") == .mic)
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

// MARK: Dialogs (Task 6)

/// The same dialog with a different line, so a read after a key differs from the one before it.
private func dialogScreen(_ n: Int) -> String { dialogScreen() + "\n  step \(n)" }

private func modelDialogScreen() -> String {
    ["", " Select model", " ❯ 1. Default (recommended)", "   2. Sonnet", "", " Enter to confirm · Esc to exit"].joined(separator: "\n")
}

@MainActor @Test func idleSendIntoDialogOpensSheetAndKeepsDraft() async throws {
    let mac = FakeMac([dialogScreen()])
    let sent = Mutex(0)
    let model = try composerModel(mac: mac, send: { _, _ in sent.withLock { $0 += 1 } })
    model.draft = "fix the bug"
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    await model.send()
    #expect(sent.withLock { $0 } == 0)
    #expect(mac.puts.withLock { $0 }.isEmpty)
    #expect(model.draft == "fix the bug")
    #expect(model.attachments == [a])
    #expect(model.dialog != nil)
    #expect(model.dialogShown == 1)
    #expect(model.pendingItems.isEmpty)
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func idleSendWithTheInputBoxGoes() async throws {
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "hello"
    await model.send()
    #expect(sent.withLock { $0 } == ["hello"])
    #expect(model.dialog == nil)
    #expect(model.dialogShown == 0)
}

@MainActor @Test func failedScreenReadStillSends() async throws {
    let mac = FakeMac()
    mac.screenError.withLock { $0 = ActionError.unavailable }
    let sent = Mutex(0)
    let model = try composerModel(mac: mac, send: { _, _ in sent.withLock { $0 += 1 } })
    model.draft = "hello"
    await model.send()
    #expect(sent.withLock { $0 } == 1)
}

@MainActor @Test func workingSendSkipsTheScreenRead() async throws {
    let mac = FakeMac([dialogScreen()])
    let sent = Mutex(0)
    let model = try composerModel(mac: mac, working: true, send: { _, _ in sent.withLock { $0 += 1 } })
    model.draft = "next"
    await model.send()
    #expect(sent.withLock { $0 } == 1)
}

@MainActor @Test func dialogClosedOnTheMacLetsTheNextSendGo() async throws {
    let mac = FakeMac([dialogScreen(), claudeScreen("")])
    let sent = Mutex(0)
    let model = try composerModel(mac: mac, send: { _, _ in sent.withLock { $0 += 1 } })
    await model.checkForDialog()
    #expect(model.dialog != nil)
    model.draft = "go"
    await model.send()                    // reads the input box: the dialog is gone, the send goes
    #expect(model.dialog == nil)
    #expect(sent.withLock { $0 } == 1)
}

@MainActor @Test func slashSendThatOpensADialogDropsItsBubbleAndShowsIt() async throws {
    // Before the send: input box. After: the /cost dialog.
    let mac = FakeMac([claudeScreen(""), dialogScreen()])
    let model = try composerModel(mac: mac)
    model.draft = "/cost"
    await model.send()
    await model.slashFollowUp?.value       // what send() scheduled (pauses are instant here)
    #expect(model.dialog != nil)
    #expect(model.dialogShown == 1)
    #expect(model.pendingItems.isEmpty)
    #expect(model.draft == "")
}

@MainActor @Test func slashFollowUpDropsOnlyItsOwnBubble() async throws {
    // /context prints inline (no dialog: its bubble waits for the record); /cost then opens a dialog.
    let mac = FakeMac([claudeScreen(""), claudeScreen(""), claudeScreen(""), claudeScreen(""), dialogScreen()])
    let model = try composerModel(mac: mac)
    model.draft = "/context"
    await model.send()
    await model.slashFollowUp?.value
    #expect(model.dialog == nil)
    #expect(model.pendingItems.map(\.text) == ["/context"])
    model.draft = "/cost"
    await model.send()
    await model.slashFollowUp?.value
    #expect(model.dialog != nil)
    #expect(model.pendingItems.map(\.text) == ["/context"])
}

@MainActor @Test func sendThatDidNotStartIntoADialogComesBack() async throws {
    // The gate read the input box, but a dialog opened before hc typed: `started` false, the text never reached Claude.
    let mac = FakeMac([claudeScreen(""), modelDialogScreen()])
    let model = try composerModel(mac: mac, started: false)
    model.draft = "hello"
    await model.send()
    #expect(model.pendingItems.isEmpty)
    #expect(model.draft == "hello")
    #expect(model.dialog != nil)
    #expect(model.dialogShown == 1)
}

@MainActor @Test func sendThatDidNotStartWithNoDialogKeepsItsBubble() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("")])
    let model = try composerModel(mac: mac, started: false)
    model.draft = "hello"
    await model.send()
    #expect(model.pendingItems.map(\.text) == ["hello"])
    #expect(model.draft == "")
    #expect(model.dialog == nil)
}

/// A dialog seen when the chat opened, then closed on the Mac (Esc there, or it closed itself): Claude stays idle, so
/// no status change clears it. The poll reads again while one is known, and the "dialog is open" chip goes.
@MainActor @Test func aDialogClosedOnTheMacGoesWhileIdle() async throws {
    let mac = FakeMac([dialogScreen(), dialogScreen(), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    await model.recheckDialog()
    #expect(model.dialog != nil)                             // still open on the Mac: stays
    await model.recheckDialog()                              // the same dialog: this poll skips its read
    #expect(model.dialog != nil)
    await model.recheckDialog()
    #expect(model.dialog == nil)                             // the input box is back: the chip goes
    #expect(mac.keys.withLock { $0 }.isEmpty)                // only reads, never a key
}

/// No dialog known: the poll doesn't read the screen for one (only a known dialog is re-checked).
@MainActor @Test func noDialogKnownMeansNoRecheck() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try composerModel(mac: mac)
    await model.recheckDialog()
    #expect(model.dialog == nil)
}

@MainActor @Test func escapeClearsTheDialogOnceTheInputIsBack() async throws {
    let mac = FakeMac([dialogScreen(), dialogScreen(), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == [["esc"]])
    #expect(model.dialog == nil)
}

@MainActor @Test func aHintedKeyIsPressedOnceInTheDialog() async throws {
    // `/model` asks for `s` (this session only) and digits: pressed like any dialog key, once.
    let mac = FakeMac([modelDialogScreen(), modelDialogScreen(), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(DialogHints.keys(in: model.dialog ?? []) == ["1", "2"])
    await model.pressDialogKey(named: "2")
    #expect(mac.keys.withLock { $0 } == [["2"]])
}

@MainActor @Test func escapeIsPressedAgainWhileTheDialogStays() async throws {
    // Config: the first Esc only leaves the search field (the screen changes, the dialog stays).
    let mac = FakeMac([dialogScreen(), dialogScreen(), dialogScreen(1), dialogScreen(1), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == [["esc"], ["esc"]])
    #expect(model.dialog == nil)
}

@MainActor @Test func escapeGivesUpAfterFourPresses() async throws {
    let mac = FakeMac([dialogScreen(0), dialogScreen(0), dialogScreen(1), dialogScreen(1), dialogScreen(2), dialogScreen(2),
                       dialogScreen(3), dialogScreen(3), dialogScreen(4)])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == Array(repeating: ["esc"], count: SendGate.maxEscapes))
    #expect(model.dialog != nil)
}

@MainActor @Test func noKeyIsPressedOnceTheInputBoxIsBack() async throws {
    // Closed on the Mac meanwhile: Enter would send the Mac's draft, Esc would clear it.
    let mac = FakeMac([dialogScreen(), claudeScreen("half typed")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.enter)
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialog == nil)
}

@MainActor @Test func noKeyIsPressedWhenTheScreenCantBeRead() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    mac.screenError.withLock { $0 = ActionError.unavailable }
    await model.pressDialogKey(.down)
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialog != nil)
    #expect(model.error != nil)
}

@MainActor @Test func otherKeysPressOnceThenShowTheNewScreen() async throws {
    let mac = FakeMac([dialogScreen(), dialogScreen(), modelDialogScreen()])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.right)
    #expect(mac.keys.withLock { $0 } == [["right"]])
    #expect(model.dialog?.contains { $0.contains("Select model") } == true)
}

@MainActor @Test func dialogClearsWhenWorkingOrBlocked() async throws {
    for state in ["working", "blocked"] {
        let mac = FakeMac([dialogScreen()])
        let (model, store) = try composerModelWithStore(mac: mac)
        await model.checkForDialog()
        #expect(model.dialog != nil)
        setStatus(store, state)
        model.syncAgent()
        #expect(model.dialog == nil, "\(state)")
    }
}

@MainActor @Test func dialogKeysAreTheKeyBarsWithoutCtrlCOrShiftTab() {
    #expect(KeyBar.dialogKeys == [.esc, .tab, .left, .up, .down, .right, .enter])
}

@MainActor @Test func escapeWaitsForTheScreenToChangeBeforeDecidingAgain() async throws {
    // hc presses after ~3 s of quiet: the first reads after the press still show the dialog as it was.
    let mac = FakeMac([dialogScreen(), dialogScreen(), dialogScreen(), dialogScreen(), dialogScreen(), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == [["esc"]])
    #expect(model.dialog == nil)
}

@MainActor @Test func escapeStopsWhenTheScreenNeverChanges() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == [["esc"]])        // not pressed again into an unknown state
    #expect(model.dialog != nil)
    #expect(model.dialogShown == 1)                        // shown, for the user to decide
}

@MainActor @Test func failedReadWithAKnownDialogRefusesTheSend() async throws {
    let mac = FakeMac([dialogScreen()])
    let sent = Mutex(0)
    let model = try composerModel(mac: mac, send: { _, _ in sent.withLock { $0 += 1 } })
    await model.checkForDialog()
    mac.screenError.withLock { $0 = ActionError.unavailable }
    let a = ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data())
    model.attach(a)
    model.draft = "hi"
    await model.send()
    #expect(sent.withLock { $0 } == 0)
    #expect(model.draft == "hi")
    #expect(model.attachments == [a])
    #expect(model.error == "Couldn't check the Mac.")
    #expect(model.dialogShown == 0)
}

@MainActor @Test func failedReadSoonAfterASlashRefusesTheSend() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen(""), claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "/context"
    await model.send()
    await model.slashFollowUp?.value                       // no dialog seen (the follow-up doesn't end the window)
    mac.screenError.withLock { $0 = ActionError.unavailable }
    model.draft = "hi"
    await model.send()
    #expect(sent.withLock { $0 } == ["/context"])
    #expect(model.draft == "hi")
    #expect(model.error == "Couldn't check the Mac.")
}

@MainActor @Test func inputBoxReadEndsTheSlashWindow() async throws {
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "/context"
    await model.send()
    await model.slashFollowUp?.value
    model.draft = "a"
    await model.send()                                     // the gate reads the input box: the window ends
    mac.screenError.withLock { $0 = ActionError.unavailable }
    model.draft = "b"
    await model.send()                                     // fails open again
    #expect(sent.withLock { $0 } == ["/context", "a", "b"])
}

@MainActor @Test func sendRightAfterASlashWaitsForItsFollowUp() async throws {
    // "/model" then "hello" within a second: the picker opens while the follow-up waits.
    let opened = Mutex(false)
    let sent = Mutex<[String]>([])
    var composer = FakeMac().deps()
    composer.pause = { _ in try await Task.sleep(for: .milliseconds(50)); opened.withLock { $0 = true } }
    let model = try composerModel(composer: composer, screen: { _ in opened.withLock { $0 } ? dialogScreen() : claudeScreen("") },
                                  send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "/model"
    await model.send()
    model.draft = "hello"
    await model.send()                                     // no await on the follow-up here: the gate does it
    #expect(sent.withLock { $0 } == ["/model"])
    #expect(model.draft == "hello")
    #expect(model.dialog != nil)
}

@MainActor @Test func recentSlashKeepsTheDialogAndTheGateWhileWorking() async throws {
    let mac = FakeMac([claudeScreen(""), dialogScreen()])
    let sent = Mutex<[String]>([])
    let (model, store) = try composerModelWithStore(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "/cost"
    await model.send()
    await model.slashFollowUp?.value
    #expect(model.dialog != nil)
    setStatus(store, "working")
    model.syncAgent()
    #expect(model.dialog != nil)                           // not cleared until a read says so
    model.draft = "next"
    await model.send()                                     // working, but the gate still reads: the dialog is up
    #expect(sent.withLock { $0 } == ["/cost"])
    #expect(model.draft == "next")
}

// MARK: Queue (Task 7)

private let queuedAbove = ["  ⎿  Queued · ctrl+enter to send now"]
private func queueScreen(_ count: Int = 1) -> String {
    claudeScreen("Press up to edit queued messages", above: Array(repeating: [#"❯ <hc from="t4r">q</hc>"#] + queuedAbove, count: count).flatMap { $0 })
}
private func userLine(_ uuid: String, _ text: String) -> String {
    #"{"type":"user","uuid":"\#(uuid)","sessionId":"s1","message":{"role":"user","content":"\#(text)"}}"#
}

@MainActor @Test func sendWhileWorkingIsQueued() async throws {
    let model = try composerModel(mac: FakeMac(), working: true)
    model.draft = "after that, say bye"
    await model.send()
    #expect(model.pendingItems.first?.queued == true)
}

/// Ruling 6: an idle send turns the terminal working during the await; it was not queued.
@MainActor @Test func idleSendThatStartsATurnIsNotQueued() async throws {
    let box = Mutex<(HerdrStore, ChatModel)?>(nil)
    let (model, store) = try composerModelWithStore(mac: FakeMac([claudeScreen("")]), send: { _, _ in
        await MainActor.run { if let (s, m) = box.withLock({ $0 }) { setStatus(s, "working"); m.syncAgent() } }
    })
    box.withLock { $0 = (store, model) }
    model.draft = "hello"
    await model.send()
    model.syncAgent()
    #expect(model.isWorking)
    #expect(model.pendingItems.first?.queued == false)
}

@MainActor @Test func editPullsTheQueueIntoTheDraftAndClearsTheMac() async throws {
    let mac = FakeMac([
        queueScreen(),                                             // before: queue, Mac input empty
        queueScreen(),                                             // Up not pressed yet (hc waits for quiet)
        claudeScreen(#"<hc from="t4r">after that, say bye</hc>"#), // pulled into the input
        claudeScreen(#"<hc from="t4r">after that, say bye</hc>"#), // the read the clear is bound to
        claudeScreen(""),                                          // after ctrl+u
    ])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "after that, say bye"
    await model.send()
    model.draft = "and more"
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 1)])
    #expect(model.draft == "after that, say bye\nand more")
    #expect(model.pendingItems.isEmpty)
    #expect(model.focusTick == 1)
    #expect(model.error == nil)
}

/// Ruling 7: a queued picture comes back as a picture, not as its path.
@MainActor @Test func editRestoresTheQueuedPictures() async throws {
    let mac = FakeMac()
    let model = try composerModel(mac: mac, working: true)
    model.attach(ComposerAttachment(id: UUID(), data: Data([1]), format: .png, thumbnail: Data()))
    model.draft = "look"
    await model.send()
    let path = "/Users/n/.hc/put/" + mac.puts.withLock { $0[0] }
    let pulled = claudeScreen("look\n\n  " + path)
    mac.screens.withLock { $0 = [queueScreen(), pulled, pulled, claudeScreen("")] }
    await model.editQueued()
    #expect(model.draft == "look")
    #expect(model.attachments.count == 1)
    #expect(model.pendingItems.isEmpty)
}

/// Ruling 5: 2 presses per line in one call, then a fresh read; more only once the screen changed.
@MainActor @Test func editClearsAMultiLineInputUntilTheReadIsEmpty() async throws {
    let three = claudeScreen("one\n  two\n  three")
    let mac = FakeMac([queueScreen(), three, three, three, claudeScreen("one"), claudeScreen("")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "one\ntwo\nthree"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 3), QueueEdit.clearKeys(lines: 1)])
    #expect(model.draft == "one\ntwo\nthree")
    #expect(model.error == nil)
}

/// A clear that never shows on screen gets no second press (it may still be waiting in hc). Ruling 3: sends
/// then read the Mac's input first and wait while it holds text.
@MainActor @Test func aStuckClearHoldsSendsUntilTheMacInputIsEmpty() async throws {
    let sent = Mutex<[String]>([])
    let mac = FakeMac([queueScreen(), claudeScreen("q")])
    let model = try composerModel(mac: mac, working: true, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 1)])
    #expect(model.error == "Check the Mac's input.")
    #expect(model.draft == "q")
    await model.send()
    #expect(model.error == "Mac input in use.")
    #expect(sent.withLock { $0 } == ["q"])
    mac.screens.withLock { $0 = [claudeScreen("")] }
    await model.send()
    #expect(sent.withLock { $0 } == ["q", "q"])
}

/// The turn ended as Up landed: the queue went to Claude and Up recalled it from history.
@MainActor @Test func editAfterTheQueueWasDeliveredClearsAndSaysSent() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("after that, say bye"), claudeScreen("after that, say bye"), claudeScreen("")])
    let (model, src, path, store) = try composerModelWithTranscript(mac: mac, working: true)
    model.draft = "after that, say bye"
    await model.send()
    mac.onKeys.withLock { $0 = { keys in
        guard keys == ["up"] else { return }
        mac.live.withLock { $0 = LiveStatus(state: "idle", statusMs: 2) }
        await MainActor.run { setStatus(store, "idle"); src.set(path, userLine("u9", "after that, say bye") + "\n") }
    } }
    await model.editQueued()
    #expect(model.draft.isEmpty)
    #expect(model.queueNote == "Sent")
    #expect(mac.keys.withLock { $0 }.last == QueueEdit.clearKeys(lines: 1))    // the recalled text is cleared
}

/// Ruling 2: Up recalled an older prompt while still working (the queue was taken first): clear it, no draft.
@MainActor @Test func upRecallingHistoryWhileWorkingIsNotAnEdit() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("earlier prompt"), claudeScreen("earlier prompt"), claudeScreen("")])
    let (model, src, path, _) = try composerModelWithTranscript(mac: mac, working: true)
    src.set(path, userLine("u1", "earlier prompt") + "\n")
    await model.refresh()
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(model.draft.isEmpty)
    #expect(model.queueNote == "Already sent")
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 1)])
}

/// Ruling 5: text that is neither the queue nor history is not ours to clear.
@MainActor @Test func upBringingUnknownTextPressesNothingMore() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("someone else's words")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"]])
    #expect(model.error == "Check the Mac's input.")
}

/// Ruling 4: Up would pull the Mac's own queued messages too.
@MainActor @Test func editRefusesWhenTheMacQueuedToo() async throws {
    let mac = FakeMac([queueScreen(2)])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Queued on the Mac too.")
}

@MainActor @Test func editRefusesWhenMacInputHasText() async throws {
    let mac = FakeMac([claudeScreen("someone typing", above: queuedAbove)])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.pendingItems.count == 1)
    #expect(model.error == "Mac input in use.")
}

/// Ruling 21: the message was taken before the tap; say so instead of doing nothing.
@MainActor @Test func editAndSendNowWithNoQueueSayAlreadySent() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(model.queueNote == "Already sent")
    model.clearQueueNote()
    await model.sendQueuedNow()
    #expect(model.queueNote == "Already sent")
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func noQueueKeysWhileBlocked() async throws {
    let mac = FakeMac([queueScreen()])
    let (model, store) = try composerModelWithStore(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    setStatus(store, "blocked")
    model.syncAgent()
    await model.editQueued()
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

/// The store can lag: a live `terminal.get` saying blocked stops the keys too.
@MainActor @Test func noQueueKeysWhenTheLiveStatusIsBlocked() async throws {
    let mac = FakeMac([queueScreen()])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    mac.live.withLock { $0 = LiveStatus(state: "blocked", statusMs: 5) }
    await model.editQueued()
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(mac.stops.withLock { $0 } == 0)
}

/// Ruling 1: the status changed between the read and the press (a new `status_ms`): nothing is pressed.
@MainActor @Test func aStatusChangeBeforeThePressAborts() async throws {
    let mac = FakeMac([queueScreen()])
    let calls = Mutex(0)
    var deps = mac.deps()
    deps.status = { _ in LiveStatus(state: "working", statusMs: calls.withLock { $0 += 1; return UInt64($0) }) }
    let model = try composerModel(composer: deps, screen: mac.screen, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Claude's status changed.")
}

/// Blocked after Up: the clear is not pressed.
@MainActor @Test func editPressesNoClearOnceBlocked() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("q")])
    let (model, store) = try composerModelWithStore(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    mac.onKeys.withLock { $0 = { keys in
        guard keys == ["up"] else { return }
        mac.live.withLock { $0 = LiveStatus(state: "blocked", statusMs: 2) }
        await MainActor.run { setStatus(store, "blocked") }
    } }
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"]])
    #expect(model.error == "Check the Mac's input.")
}

@MainActor @Test func queuedButtonsHideOnceTheTurnEnds() async throws {
    let (model, store) = try composerModelWithStore(mac: FakeMac(), working: true)
    model.draft = "q"
    await model.send()
    #expect(model.pendingItems.first?.queued == true)
    setStatus(store, "idle")
    model.syncAgent()
    #expect(model.pendingItems.first?.queued == false)        // still pending, but no buttons
    setStatus(store, "working", seq: 101)                      // the queued message's own turn
    model.syncAgent()
    #expect(model.pendingItems.first?.queued == false)
}

@MainActor @Test func bothQueueActionsAreBusyWhileEitherRuns() async throws {
    let gate = AsyncStream<Void>.makeStream()
    let mac = FakeMac([queueScreen()])
    var deps = mac.deps()
    deps.keys = { _, _ in for await _ in gate.stream { break }; return KeysOutcome() }          // hold the keys call open
    let model = try composerModel(composer: deps, screen: mac.screen, working: true)
    model.draft = "q"
    await model.send()
    let task = Task { await model.sendQueuedNow() }
    while !model.isQueueActionBusy { await Task.yield() }
    await model.editQueued()                                              // ignored while busy
    gate.continuation.yield(); gate.continuation.finish()
    await task.value
    #expect(!model.isQueueActionBusy)
}

/// Ruling 1: Send now withdraws (as Edit), interrupts like Stop, then sends a new, unqueued message. No ctrl+enter.
@MainActor @Test func sendNowWithdrawsInterruptsAndSendsAgain() async throws {
    let sent = Mutex<[String]>([])
    let mac = FakeMac([queueScreen(), claudeScreen("q"), claudeScreen("q"), claudeScreen("")])
    let model = try composerModel(mac: mac, working: true, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "q"
    await model.send()
    model.draft = "typing"
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 1)])
    #expect(!mac.keys.withLock { $0 }.joined().contains("ctrl+enter"))
    #expect(mac.stops.withLock { $0 } == 1)
    #expect(sent.withLock { $0 } == ["q", "q"])
    #expect(model.pendingItems.count == 1 && model.pendingItems.first?.queued == false)
    #expect(model.draft == "typing")
}

/// An interrupt that didn't stop Claude: nothing is sent; the words go back to the draft.
@MainActor @Test func sendNowThatCannotInterruptKeepsTheWords() async throws {
    let sent = Mutex<[String]>([])
    let mac = FakeMac([queueScreen(), claudeScreen("q"), claudeScreen("q"), claudeScreen("")])
    mac.stopOutcome.withLock { $0 = "still_working" }
    let model = try composerModel(mac: mac, working: true, send: { _, t in sent.withLock { $0.append(t) } })
    model.draft = "q"
    await model.send()
    await model.sendQueuedNow()
    #expect(sent.withLock { $0 } == ["q"])
    #expect(model.draft == "q")
    #expect(model.error == "Couldn't interrupt.")
    #expect(model.pendingItems.isEmpty)
}

@MainActor @Test func sendNowRefusesWithMacText() async throws {
    let mac = FakeMac([claudeScreen("typing", above: queuedAbove)])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Mac input in use.")
}

// MARK: Prompt suggestion

@MainActor @Test func suggestionAppearsAfterTurnEndsWithEmptyDraft() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("run it again"), claudeScreen("run it again")])
    let model = try composerModel(mac: mac)
    await model.lookForSuggestion()
    #expect(model.suggestion == "run it again")
}

/// The placeholder is drawn before any suggestion exists; it must redraw when one arrives.
@MainActor @Test func aViewReadingTheSuggestionRedrawsWhenOneArrives() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("run it again"), claudeScreen("run it again")])
    let model = try composerModel(mac: mac)
    let changed = Mutex(false)
    withObservationTracking { _ = model.visibleSuggestion } onChange: { changed.withLock { $0 = true } }
    await model.lookForSuggestion()
    #expect(model.visibleSuggestion == "run it again")
    #expect(changed.withLock { $0 })
}

@MainActor @Test func typingHidesAndSendWithEmptyDraftSendsIt() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("run it again"), claudeScreen("run it again"), claudeScreen("run it again")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    model.draft = "x"
    #expect(model.visibleSuggestion == nil)
    model.draft = ""
    await model.send()
    #expect(sent.withLock { $0 } == ["run it again"])
    #expect(model.suggestion == nil)
}

@MainActor @Test func useSuggestionFillsTheDraft() async throws {
    let model = try composerModel(mac: FakeMac([claudeScreen(""), claudeScreen("a"), claudeScreen("a")]))
    await model.lookForSuggestion()
    model.useSuggestion()
    #expect(model.draft == "a")
    #expect(model.suggestion == nil)
}

@MainActor @Test func noSuggestionLookWhileAttached() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("a"), claudeScreen("a")])
    let model = try composerModel(mac: mac)
    model.attach(.init(id: UUID(), data: Data([1]), format: .png, thumbnail: Data()))
    await model.lookForSuggestion()
    #expect(model.suggestion == nil)
}

@MainActor @Test func noSuggestionLookWhileAQueuedBubbleIsPending() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("a"), claudeScreen("a")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "later"
    await model.send()
    #expect(model.pendingItems.first?.queued == true)
    await model.lookForSuggestion()
    #expect(model.suggestion == nil)
}

@MainActor @Test func suggestionLooksAfterTheTurnEndsAndClearsWhenWorkingOrBlocked() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on")])
    let (model, store) = try composerModelWithStore(mac: mac, working: true)
    let running = Task { await model.run() }
    defer { running.cancel() }
    func wait(_ ok: @MainActor () -> Bool) async throws {
        for _ in 0..<400 { if ok() { return }; try await Task.sleep(for: .milliseconds(25)) }
        Issue.record("timed out")
    }
    try await Task.sleep(for: .milliseconds(100))
    setStatus(store, "idle", seq: 10)
    try await wait { model.suggestion == "go on" }
    setStatus(store, "blocked", seq: 11)
    try await wait { model.suggestion == nil }
    #expect(model.visibleSuggestion == nil)
}

@MainActor @Test func suggestionClearsWhenAgentStartsWorking() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on")])
    let (model, store) = try composerModelWithStore(mac: mac, working: false)
    await model.lookForSuggestion()
    #expect(model.suggestion == "go on")
    setStatus(store, "working", seq: 12)
    model.syncAgent()
    #expect(model.suggestion == nil)
}

@MainActor @Test func sendButtonModeForASuggestion() {
    #expect(TrailingButton.mode(sending: false, draft: "", hasSuggestion: true) == .send)
    #expect(TrailingButton.mode(sending: false, draft: "") == .mic)
}

/// `terminal.get` without a state or a `status_ms` can't tell a change: nothing is pressed.
@MainActor @Test func anIncompleteLiveStatusPressesNothing() async throws {
    for live in [LiveStatus(state: nil, statusMs: 1), LiveStatus(state: "working", statusMs: nil)] {
        let mac = FakeMac([queueScreen()])
        mac.live.withLock { $0 = live }
        let model = try composerModel(mac: mac, working: true)
        model.draft = "q"
        await model.send()
        await model.editQueued()
        await model.sendQueuedNow()
        #expect(mac.keys.withLock { $0 }.isEmpty)
        #expect(model.error == "Claude's status changed.")
    }
}

/// Up went, then a read failed: the text may be in the Mac's input. Say so, hide the buttons, hold sends.
@MainActor @Test func aFailureAfterUpFlagsTheMacInput() async throws {
    for failing in ["status", "pause"] {
        let sent = Mutex<[String]>([])
        let mac = FakeMac([queueScreen(), claudeScreen("q")])
        let upDone = Mutex(false)
        mac.onKeys.withLock { $0 = { keys in if keys == ["up"] { upDone.withLock { $0 = true } } } }
        var deps = mac.deps()
        if failing == "status" {
            deps.status = { _ in if upDone.withLock({ $0 }) { throw ActionError.offline }; return LiveStatus(state: "working", statusMs: 1) }
        } else {
            deps.pause = { _ in if upDone.withLock({ $0 }) { throw ActionError.offline } }
        }
        let model = try composerModel(composer: deps, screen: mac.screen, working: true, send: { _, t in sent.withLock { $0.append(t) } })
        model.draft = "q"
        await model.send()
        if failing == "status" { await model.editQueued() } else { await model.sendQueuedNow() }
        #expect(mac.keys.withLock { $0 } == [["up"]])
        #expect(model.error == "Check the Mac's input.")
        #expect(model.pendingItems.allSatisfy { !$0.queued })
        model.draft = "next"
        await model.send()
        #expect(model.error == "Mac input in use.")
        #expect(sent.withLock { $0 } == ["q"])
    }
}

// MARK: Prompt suggestion, fix round 1

@MainActor @Test func suggestionNotSentWhenTheMacNoLongerShowsIt() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on"), claudeScreen("something else")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    #expect(model.suggestion == "go on")
    await model.send()
    #expect(sent.withLock { $0 }.isEmpty)
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.suggestion == nil)
    #expect(model.error == nil)
}

@MainActor @Test func suggestionNotSentWhenADialogCoversIt() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on"), dialogScreen()])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    await model.send()
    #expect(sent.withLock { $0 }.isEmpty)
    #expect(model.suggestion == nil)
}

@MainActor @Test func staleSuggestionIsNotShownOrSent() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on"), claudeScreen("go on")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    #expect(model.visibleSuggestion == "go on")
    model.suggestionLifetime = -1
    #expect(model.visibleSuggestion == nil)
    await model.send()
    #expect(sent.withLock { $0 }.isEmpty)
}

@MainActor @Test func slashSuggestionGoesThroughTheGate() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("/help"), claudeScreen("/help"), claudeScreen("/help")])
    let sent = Mutex<[String]>([])
    let model = try composerModel(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    await model.send()
    #expect(sent.withLock { $0 } == ["/help"])
}

@MainActor @Test func suggestionLooksAfterABlockedPromptIsAnswered() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on")])
    let (model, store) = try composerModelWithStore(mac: mac, working: false)
    setStatus(store, "blocked", seq: 20)
    model.syncAgent()
    setStatus(store, "idle", seq: 21)
    model.syncAgent()
    for _ in 0..<400 where model.suggestion == nil { try await Task.sleep(for: .milliseconds(25)) }
    #expect(model.suggestion == "go on")
}

@MainActor @Test func suggestionCancelledMidReadIsDropped() async throws {
    let reading = Mutex(false)
    var composer = FakeMac().deps()
    composer.pause = { _ in }
    let model = try composerModel(composer: composer, screen: { _ in
        reading.withLock { $0 = true }
        try await Task.sleep(for: .milliseconds(150))
        return claudeScreen("go on")
    })
    let task = Task { await model.lookForSuggestion() }
    for _ in 0..<200 where !reading.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
    task.cancel()
    await task.value
    #expect(model.suggestion == nil)
}

// MARK: Final review fixes

/// Leaves "q" in the Mac's input after a stuck clear: the Mac-input flag is up.
/// What the chat sent, shared with a helper.
private final class Sent: Sendable {
    let texts = Mutex<[String]>([])
    var all: [String] { texts.withLock { $0 } }
}

@MainActor private func flaggedModel(_ mac: FakeMac, sent: Sent) async throws -> (ChatModel, HerdrStore) {
    mac.screens.withLock { $0 = [queueScreen(), claudeScreen("q")] }
    let (model, store) = try composerModelWithStore(mac: mac, working: true, send: { _, t in sent.texts.withLock { $0.append(t) } })
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(model.error == "Check the Mac's input.")
    return (model, store)
}

/// I1: a turn only starts once the Mac's input was submitted, so it is empty again.
@MainActor @Test func aTurnStartingClearsTheMacInputFlag() async throws {
    let sent = Sent()
    let mac = FakeMac()
    let (model, store) = try await flaggedModel(mac, sent: sent)
    setStatus(store, "idle", seq: 10)
    model.syncAgent()
    setStatus(store, "working", seq: 11)
    model.syncAgent()
    #expect(model.error == nil)
    mac.screens.withLock { $0 = [claudeScreen("some ghost")] }
    model.draft = "next"
    await model.send()
    #expect(sent.all == ["q", "next"])
}

/// I1: Claude's ghost suggestion reads as text; once picked after the flag went up, it counts as an empty input.
@MainActor @Test func claudesGhostSuggestionDoesNotHoldTheMacInputFlag() async throws {
    let sent = Sent()
    let mac = FakeMac()
    let (model, store) = try await flaggedModel(mac, sent: sent)
    // The Mac's user cleared the input, the turn ended, and Claude shows its ghost.
    mac.screens.withLock { $0 = [claudeScreen(""), claudeScreen("say ok"), claudeScreen("say ok")] }
    model.draft = ""                                       // the look runs only with an empty composer
    setStatus(store, "idle", seq: 10)
    model.syncAgent()
    await model.suggestionTask?.value
    #expect(model.suggestion == "say ok")
    model.draft = "hi"
    await model.send()
    #expect(sent.all == ["q", "hi"])
    #expect(model.error == nil)
}

/// I1: a ghost seen before the flag went up says nothing about the text left since.
@MainActor @Test func aGhostFromBeforeTheFlagDoesNotClearIt() async throws {
    let sent = Mutex<[String]>([])
    let mac = FakeMac([claudeScreen(""), claudeScreen("q"), claudeScreen("q")])
    let (model, store) = try composerModelWithStore(mac: mac, send: { _, t in sent.withLock { $0.append(t) } })
    await model.lookForSuggestion()
    #expect(model.suggestion == "q")
    setStatus(store, "working", seq: 10)
    model.syncAgent()
    mac.screens.withLock { $0 = [queueScreen(), claudeScreen("q")] }
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(model.error == "Check the Mac's input.")
    model.draft = ""
    setStatus(store, "idle", seq: 11)
    model.syncAgent()
    await model.suggestionTask?.value
    model.draft = "hi"
    await model.send()
    #expect(model.error == "Mac input in use.")
    #expect(sent.withLock { $0 } == ["q"])
}

/// Minor 7: a transcript read doesn't hide the warning while the flag is up.
@MainActor @Test func aReloadKeepsTheMacInputWarning() async throws {
    let sent = Sent()
    let (model, _) = try await flaggedModel(FakeMac(), sent: sent)
    await model.refresh()
    #expect(model.error == "Check the Mac's input.")
}

/// I2: the store can lag; a live `terminal.get` saying blocked means an approval picker, not a dialog.
@MainActor @Test func noDialogKeyWhenTheLiveStatusIsBlocked() async throws {
    let mac = FakeMac([dialogScreen()])
    mac.live.withLock { $0 = LiveStatus(state: "idle", statusMs: 1) }
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    mac.live.withLock { $0 = LiveStatus(state: "blocked", statusMs: 2) }
    await model.pressDialogKey(.enter)
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialog == nil)                           // the sheet closes; the approve handoff takes over
}

/// I2: a live blocked status makes a re-read close the dialog too.
@MainActor @Test func aDialogReadWhileLiveBlockedClosesIt() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    mac.live.withLock { $0 = LiveStatus(state: "blocked", statusMs: 2) }
    await model.checkForDialog()
    #expect(model.dialog == nil)
}

/// I2: each dialog key is bound to the status read with its screen: blocked or changed by the press, no key.
@MainActor @Test func aStatusChangeBeforeADialogKeyAborts() async throws {
    for next in [LiveStatus(state: "blocked", statusMs: 2), LiveStatus(state: "idle", statusMs: 2)] {
        let mac = FakeMac([dialogScreen()])
        let calls = Mutex(0)
        var deps = mac.deps()
        deps.status = { _ in calls.withLock { $0 += 1; return $0 } <= 2 ? LiveStatus(state: "idle", statusMs: 1) : next }
        let model = try composerModel(composer: deps, screen: mac.screen)
        await model.checkForDialog()                       // call 1
        await model.pressDialogKey(.enter)                 // call 2 with the read, call 3 right before the press
        #expect(mac.keys.withLock { $0 }.isEmpty)
        #expect(model.error == "Claude's status changed.")
    }
}

/// I2: without a state or `status_ms` a change can't be told: no key. A failed `terminal.get` neither.
@MainActor @Test func anIncompleteOrFailedLiveStatusPressesNoDialogKey() async throws {
    for live in [LiveStatus(state: nil, statusMs: 1), LiveStatus(state: "idle", statusMs: nil), nil] {
        let mac = FakeMac([dialogScreen()])
        var deps = mac.deps()
        deps.status = { _ in guard let live else { throw ActionError.offline }; return live }
        let model = try composerModel(composer: deps, screen: mac.screen)
        await model.checkForDialog()
        await model.pressDialogKey(.esc)
        #expect(mac.keys.withLock { $0 }.isEmpty)
        #expect(model.error != nil)
    }
}

/// Minor 1: leaving the chat stops a suggestion look still in flight.
@MainActor @Test func runEndingCancelsTheSuggestionLook() async throws {
    let mac = FakeMac([claudeScreen("")])
    var deps = mac.deps()
    deps.pause = { try await Task.sleep(for: $0 * 100) }
    let r = try composerModelWithTranscript(composer: deps, screen: mac.screen, working: true)
    let running = Task { await r.model.run() }
    try await Task.sleep(for: .milliseconds(100))
    setStatus(r.store, "idle", seq: 10)
    for _ in 0..<200 where r.model.suggestionTask == nil { try await Task.sleep(for: .milliseconds(5)) }
    let look = try #require(r.model.suggestionTask)
    running.cancel()
    await running.value
    #expect(look.isCancelled)
}

/// Minor 2: a suggestion clears itself at expiry (`Date.now` isn't observed).
@MainActor @Test func suggestionClearsAtExpiry() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on")])
    let model = try composerModel(mac: mac)
    model.suggestionLifetime = 0.05
    await model.lookForSuggestion()
    #expect(model.suggestion == "go on")
    for _ in 0..<200 where model.suggestion != nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(model.suggestion == nil)
}

/// Minor 2: a send that finds the suggestion stale drops it.
@MainActor @Test func sendDropsAStaleSuggestion() async throws {
    let mac = FakeMac([claudeScreen(""), claudeScreen("go on"), claudeScreen("go on")])
    let model = try composerModel(mac: mac)
    await model.lookForSuggestion()
    model.suggestionLifetime = -1
    await model.send()
    #expect(model.suggestion == nil)
}

/// I3: pasted or dropped pictures are added one after another, up to the cap.
@MainActor @Test func pastedPicturesAreAddedInOrderUpToTheCap() async throws {
    let model = try composerModel(mac: FakeMac())
    let png = try orientedPNG(width: 40, height: 20, orientation: 1)
    await ImageLoading.add(Array(repeating: ImagePayload(data: png), count: ImageUploadPolicy.maxImages + 2), to: model).value
    #expect(model.attachments.count == ImageUploadPolicy.maxImages)
}
