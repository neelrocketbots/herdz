import Foundation
import Testing
@testable import HerdieCore

@Test(arguments: [
    ("App/Herdie/Chat/ChatView.swift", FileRef(path: "App/Herdie/Chat/ChatView.swift")),
    ("App/Herdie/Chat/ChatView.swift:42", FileRef(path: "App/Herdie/Chat/ChatView.swift", line: 42)),
    ("src/a.ts:12:5", FileRef(path: "src/a.ts", line: 12)),
    ("src/a.ts#L7", FileRef(path: "src/a.ts", line: 7)),
    ("src/a.ts#L7-L20", FileRef(path: "src/a.ts", line: 7)),
    ("/Users/me/notes.md", FileRef(path: "/Users/me/notes.md")),
    ("~/notes/todo.txt", FileRef(path: "~/notes/todo.txt")),
    ("Package.swift", FileRef(path: "Package.swift")),
    ("Makefile", FileRef(path: "Makefile")),
    ("file:///Users/me/My%20Notes.md", nil),
    ("file:///Users/me/a.md", FileRef(path: "/Users/me/a.md")),
    ("docs/a-b_c.v2.yml", FileRef(path: "docs/a-b_c.v2.yml")),
])
func parsesFileReferences(token: String, expected: FileRef?) {
    #expect(FileRef.parse(token) == expected)
}

@Test(arguments: [
    "self.items", "URL.init", "e.g", "v1.2.3", "12:30", "https://example.com/a.md", "mailto:a@b.c",
    "npm run build", "App/Herdie/Chat", "src/", "a.swift:x", "foo()", "#section", "www.example.com", "",
])
func rejectsNonFiles(token: String) {
    #expect(FileRef.parse(token) == nil)
}

@Test func urlRoundTripsAwkwardPaths() throws {
    for ref in [FileRef(path: "a b&c+d=e?.swift", line: 3), FileRef(path: "/x/y.md"), FileRef(path: "~/ü/ñ.txt", line: 1)] {
        #expect(ref.url.scheme == "herdie-file")
        #expect(FileRef(url: ref.url) == ref)
    }
    #expect(FileRef(url: URL(string: "https://example.com")!) == nil)
    #expect(FileRef(url: URL(string: "herdie-file://open")!) == nil)
}

@Test func resolvesAgainstCwdAndHome() {
    #expect(FilePaths.resolve("src/a.ts", cwd: "/Users/me/app", home: "/Users/me") == "/Users/me/app/src/a.ts")
    #expect(FilePaths.resolve("./src/../lib/b.ts", cwd: "/Users/me/app", home: "/Users/me") == "/Users/me/app/lib/b.ts")
    #expect(FilePaths.resolve("~/notes.md", cwd: "/Users/me/app", home: "/Users/me") == "/Users/me/notes.md")
    #expect(FilePaths.resolve("~", cwd: "/x", home: "/Users/me") == "/Users/me")
    #expect(FilePaths.resolve("/etc//hosts", cwd: "/x", home: "/Users/me") == "/etc/hosts")
    #expect(FilePaths.resolve("../../../../a.txt", cwd: "/x", home: "/h") == "/a.txt")
    #expect(FilePaths.home(configDir: "/Users/me/.claude3") == "/Users/me")
    #expect(FilePaths.directory(of: "/Users/me/app/README.md") == "/Users/me/app")
}

@Test func fileKinds() {
    #expect(FileKind.of(path: "/a/README.md") == .markdown)
    #expect(FileKind.of(path: "/a/notes.MARKDOWN") == .markdown)
    for ext in ["png", "jpg", "JPEG", "gif", "heic", "webp"] { #expect(FileKind.of(path: "/a/x.\(ext)") == .image) }
    #expect(FileKind.of(path: "/a/main.swift") == .text)
    #expect(FileKind.of(path: "/a/Makefile") == .text)
}

private func link(_ path: String, _ line: Int? = nil) -> String { FileRef(path: path, line: line).url.absoluteString }

@Test func rewritesCodeSpansThatAreFiles() {
    #expect(MarkdownLinks.rewrite("Open `App/Chat.swift:42` now") == "Open [`App/Chat.swift:42`](\(link("App/Chat.swift", 42))) now")
    #expect(MarkdownLinks.rewrite("Call `self.items` here") == "Call `self.items` here")
    #expect(MarkdownLinks.rewrite("Run ``a `b` c.swift`` ok") == "Run ``a `b` c.swift`` ok")
}

@Test func rewritesFileLinkDestinationsOnly() {
    #expect(MarkdownLinks.rewrite("[view](App/View.swift#L10)") == "[view](\(link("App/View.swift", 10)))")
    #expect(MarkdownLinks.rewrite("[docs](https://example.com/a.md)") == "[docs](https://example.com/a.md)")
    #expect(MarkdownLinks.rewrite("[top](#usage)") == "[top](#usage)")
    // A code span inside link text is not wrapped again (no nested links); the destination still is.
    #expect(MarkdownLinks.rewrite("[`a.swift`](a.swift)") == "[`a.swift`](\(link("a.swift")))")
    #expect(MarkdownLinks.rewrite("[see `a.swift` here](https://x.dev)") == "[see `a.swift` here](https://x.dev)")
}

@Test func leavesFencedCodeAndStrayBackticksAlone() {
    let md = "```swift\nlet p = `a.swift`\n```\nthen `b.swift`"
    #expect(MarkdownLinks.rewrite(md) == "```swift\nlet p = `a.swift`\n```\nthen [`b.swift`](\(link("b.swift")))")
    #expect(MarkdownLinks.rewrite("a ` b.swift") == "a ` b.swift")
    #expect(MarkdownLinks.rewrite("plain text") == "plain text")
}

@Test(arguments: ["a.swift:0", "a.swift#L0", "a.swift:99999999999999999999", "a.swift#L99999999999999999999"])
func invalidLineKeepsPathWithoutLine(token: String) {
    #expect(FileRef.parse(token) == FileRef(path: "a.swift"))
}

@Test func urlRejectsNonPositiveLines() {
    let base = "herdie-file://open?path=a.swift&line="
    #expect(FileRef(url: URL(string: base + "-3")!) == FileRef(path: "a.swift"))
    #expect(FileRef(url: URL(string: base + "+3")!) == FileRef(path: "a.swift"))
    #expect(FileRef(url: URL(string: base + "0")!) == FileRef(path: "a.swift"))
    #expect(FileRef(url: URL(string: base + "7")!) == FileRef(path: "a.swift", line: 7))
}

@Test func leavesImageDestinationsAlone() {
    #expect(MarkdownLinks.rewrite("![alt](a.png)") == "![alt](a.png)")
    #expect(MarkdownLinks.rewrite("![`a.swift`](b.swift)") == "![`a.swift`](b.swift)")
    // A normal link after an image is still rewritten.
    #expect(MarkdownLinks.rewrite("![x](a.png) and [y](b.swift)") == "![x](a.png) and [y](\(link("b.swift")))")
}

@Test func fenceClosesOnlyOnSameCharAndAtLeastSameLength() {
    // A three-backtick line does not close a four-backtick fence.
    let md = "````md\n```\nlet p = `a.swift`\n````\nthen `b.swift`"
    #expect(MarkdownLinks.rewrite(md) == "````md\n```\nlet p = `a.swift`\n````\nthen [`b.swift`](\(link("b.swift")))")
    // A tilde line does not close a backtick fence.
    let mixed = "```\n~~~\n`a.swift`\n```\n`b.swift`"
    #expect(MarkdownLinks.rewrite(mixed) == "```\n~~~\n`a.swift`\n```\n[`b.swift`](\(link("b.swift")))")
    // A closing fence carries no info string.
    let info = "```\n```swift\n`a.swift`\n```\n`b.swift`"
    #expect(MarkdownLinks.rewrite(info) == "```\n```swift\n`a.swift`\n```\n[`b.swift`](\(link("b.swift")))")
}

@Test func pathsShowRelativeOnlyWhenPlainlyInside() {
    #expect(FilePaths.relative("/Users/me/p/src/a.swift", to: "/Users/me/p") == "src/a.swift")
    #expect(FilePaths.relative("/Users/me/p/src/a.swift", to: "/Users/me/p/") == "src/a.swift")
    #expect(FilePaths.relative("/Users/me/p2/a.swift", to: "/Users/me/p") == nil)
    #expect(FilePaths.relative("/Users/me/p/../q/a.swift", to: "/Users/me/p") == nil)
    #expect(FilePaths.relative("/Users/me/p//a.swift", to: "/Users/me/p") == nil)
    #expect(FilePaths.relative("/Users/me/p", to: "/Users/me/p") == nil)
    #expect(FilePaths.relative("/a.swift", to: "/") == nil)
    #expect(FilePaths.relative("/Users/me/p/a.swift", to: nil) == nil)
}
