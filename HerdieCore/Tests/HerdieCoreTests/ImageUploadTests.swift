import Foundation
import Testing
@testable import HerdieCore

@Test func scalingKeepsAspectAndNeverUpscales() {
    #expect(ImageUploadPolicy.scaledSize(width: 1320, height: 2868, maxEdge: 2000) == (920, 2000))
    #expect(ImageUploadPolicy.scaledSize(width: 2868, height: 1320, maxEdge: 2000) == (2000, 920))
    #expect(ImageUploadPolicy.scaledSize(width: 640, height: 480, maxEdge: 2000) == (640, 480))
    #expect(ImageUploadPolicy.scaledSize(width: 1, height: 5000, maxEdge: 2000) == (1, 2000))
}

@Test func ladderTriesPNGThenJPEGThenSmaller() {
    let a = ImageUploadPolicy.attempts(width: 1320, height: 2868)
    #expect(a.first == .init(format: .png, quality: 1, maxEdge: 2000))
    #expect(a[1] == .init(format: .jpeg, quality: 0.85, maxEdge: 2000))
    #expect(a[2] == .init(format: .jpeg, quality: 0.7, maxEdge: 2000))
    #expect(a.map(\.maxEdge).last == 800)
    #expect(Set(a.map(\.maxEdge)) == [2000, 1500, 1100, 800])
    // A small image doesn't get "smaller" rungs above its own size.
    #expect(ImageUploadPolicy.attempts(width: 600, height: 400).map(\.maxEdge).allSatisfy { $0 <= 600 })
}

@Test func fitStopsAtTheFirstThatFits() {
    var tried: [ImageUploadPolicy.Attempt] = []
    let r = ImageUploadPolicy.fit(width: 3000, height: 2000) { a in
        tried.append(a)
        return Data(count: a.format == .png ? ImageUploadPolicy.maxBytes + 1 : 1000)
    }
    #expect(r?.format == .jpeg)
    #expect(tried.count == 2)
    #expect(ImageUploadPolicy.fit(width: 10, height: 10) { _ in nil } == nil)
}

@Test func namesAreShortAndKeepTheExtension() {
    let id = UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000")!
    #expect(ImageUploadPolicy.fileName(id, .png) == "herdie-1a2b3c4d.png")
    #expect(ImageUploadPolicy.fileName(id, .jpeg) == "herdie-1a2b3c4d.jpg")
}

@Test func messagePutsPathsAfterTheText() {
    #expect(AttachmentMessage.compose(text: "what's wrong?", paths: ["/p/a.png"]) == "what's wrong?\n\n/p/a.png")
    #expect(AttachmentMessage.compose(text: "", paths: ["/p/a.png", "/p/b.png"]) == "/p/a.png /p/b.png")
    #expect(AttachmentMessage.compose(text: "hi", paths: []) == "hi")
    #expect(AttachmentMessage.compose(text: "x", paths: ["/p/my shot.png"]) == #"x\#n\#n/p/my\ shot.png"#)
}

@Test func recordWithImagePlaceholdersMatchesTheSend() {
    let sent = AttachmentMessage.compose(text: "what's wrong?", paths: ["/p/a.png"])
    #expect(AttachmentMessage.matches(sent: sent, paths: ["/p/a.png"], record: "what's wrong?\n\n[Image #1]"))
    #expect(AttachmentMessage.matches(sent: sent, paths: ["/p/a.png"], record: "[Image #1]what's wrong?"))
    #expect(AttachmentMessage.matches(sent: sent, paths: ["/p/a.png"], record: "what's wrong?"))
    #expect(AttachmentMessage.matches(sent: sent, paths: ["/p/a.png"], record: sent))
    #expect(!AttachmentMessage.matches(sent: sent, paths: ["/p/a.png"], record: "something else"))
}
