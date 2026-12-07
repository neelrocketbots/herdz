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

@MainActor @Test func escapeClearsTheDialogOnceTheInputIsBack() async throws {
    let mac = FakeMac([dialogScreen(), dialogScreen(), claudeScreen("")])
    let model = try composerModel(mac: mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    await model.pressDialogKey(.esc)
    #expect(mac.keys.withLock { $0 } == [["esc"]])
    #expect(model.dialog == nil)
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
private func queueScreen() -> String { claudeScreen("Press up to edit queued messages", above: [#"❯ <hc from="t4r">q</hc>"#] + queuedAbove) }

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

/// Ruling 5: 2 presses per line in one call, then a fresh read; more only once the screen changed.
@MainActor @Test func editClearsAMultiLineInputUntilTheReadIsEmpty() async throws {
    let mac = FakeMac([
        queueScreen(),
        claudeScreen("one\n  two\n  three"),
        claudeScreen("one\n  two\n  three"),                       // the clear not landed yet
        claudeScreen("one"),                                       // partly cleared
        claudeScreen(""),
    ])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 3), QueueEdit.clearKeys(lines: 1)])
    #expect(model.draft == "one\ntwo\nthree")
    #expect(model.error == nil)
}

/// A clear that never shows on screen gets no second press (it may still be waiting in hc).
@MainActor @Test func editStopsPressingWhenTheScreenNeverChanges() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("stuck")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.editQueued()
    #expect(mac.keys.withLock { $0 } == [["up"], QueueEdit.clearKeys(lines: 1)])
    #expect(model.error == "Check the Mac's input.")
}

@MainActor @Test func editAfterTurnEndedClearsAndSaysSent() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("after that, say bye"), claudeScreen("")])
    let (model, store) = try composerModelWithStore(mac: mac, working: true)
    model.draft = "after that, say bye"
    await model.send()
    mac.onKeys.withLock { $0 = { keys in if keys == ["up"] { await MainActor.run { setStatus(store, "idle") } } } }
    await model.editQueued()
    #expect(model.draft.isEmpty)
    #expect(model.queueNote == "Sent")
    #expect(mac.keys.withLock { $0 }.last == QueueEdit.clearKeys(lines: 1))    // the recalled text is cleared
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

/// Blocked after Up: the clear is not pressed.
@MainActor @Test func editPressesNoClearOnceBlocked() async throws {
    let mac = FakeMac([queueScreen(), claudeScreen("q")])
    let (model, store) = try composerModelWithStore(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    mac.onKeys.withLock { $0 = { keys in if keys == ["up"] { await MainActor.run { setStatus(store, "blocked") } } } }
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
    let mac = FakeMac([claudeScreen("", above: queuedAbove)])
    var deps = mac.deps()
    deps.keys = { _, _ in for await _ in gate.stream { break } }          // hold the keys call open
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

@MainActor @Test func sendNowPressesCtrlEnter() async throws {
    let mac = FakeMac([claudeScreen("", above: queuedAbove), claudeScreen("")])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "q"
    await model.send()
    await model.sendQueuedNow()
    #expect(mac.keys.withLock { $0 } == [QueueEdit.sendNowKeys])
    #expect(model.pendingItems.first?.queued == false)                    // a normal send now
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
