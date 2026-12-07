import Testing
@testable import HerdieCore

@Test func swiftLine() {
    var inBlock = false
    let t = SyntaxHighlighter.tokens(#"let n = 42 // "answer""#, .swift, inBlockComment: &inBlock)
    #expect(t == [
        SyntaxToken(.keyword, "let"), SyntaxToken(.plain, " n = "), SyntaxToken(.number, "42"),
        SyntaxToken(.plain, " "), SyntaxToken(.comment, #"// "answer""#),
    ])
}

@Test func stringsKeepEscapedQuotes() {
    var inBlock = false
    let t = SyntaxHighlighter.tokens(#"x = "a \"b\" c" + y"#, .javascript, inBlockComment: &inBlock)
    #expect(t[1] == SyntaxToken(.string, #""a \"b\" c""#))
    #expect(t.last == SyntaxToken(.plain, " + y"))
}

@Test func blockCommentSpansLines() {
    let lines = ["a /* start", "middle", "end */ return b"]
    let t = SyntaxHighlighter.highlight(lines, .swift)
    #expect(t[0] == [SyntaxToken(.plain, "a "), SyntaxToken(.comment, "/* start")])
    #expect(t[1] == [SyntaxToken(.comment, "middle")])
    #expect(t[2] == [SyntaxToken(.comment, "end */"), SyntaxToken(.plain, " "), SyntaxToken(.keyword, "return"), SyntaxToken(.plain, " b")])
}

@Test func hashCommentsOnlyAfterSpace() {
    var inBlock = false
    #expect(SyntaxHighlighter.tokens("echo a#b # note", .shell, inBlockComment: &inBlock)
        == [SyntaxToken(.plain, "echo a#b "), SyntaxToken(.comment, "# note")])
}

@Test func digitsInsideIdentifiersAreNotNumbers() {
    var inBlock = false
    #expect(SyntaxHighlighter.tokens("x2 = 0x1F", .python, inBlockComment: &inBlock)
        == [SyntaxToken(.plain, "x2 = "), SyntaxToken(.number, "0x1F")])
}

@Test func sqlKeywordsIgnoreCase() {
    var inBlock = false
    #expect(SyntaxHighlighter.tokens("SELECT a", .sql, inBlockComment: &inBlock).first == SyntaxToken(.keyword, "SELECT"))
}

@Test func plainLanguageAndMinifiedLinesAreOneToken() {
    var inBlock = false
    #expect(SyntaxHighlighter.tokens("let x = 1", .plain, inBlockComment: &inBlock) == [SyntaxToken(.plain, "let x = 1")])
    let minified = String(repeating: "var a=\"b\";", count: 100_000)   // 1 MB on one line
    let clock = ContinuousClock()
    var t: [SyntaxToken] = []
    let elapsed = clock.measure { t = SyntaxHighlighter.tokens(minified, .javascript, inBlockComment: &inBlock) }
    #expect(t == [SyntaxToken(.plain, minified)])
    #expect(elapsed < .milliseconds(200))
}

@Test func twoThousandLinesHighlightQuickly() {
    let lines = Array(repeating: #"    let value = compute("text", 12) // note"#, count: 2_000)
    let clock = ContinuousClock()
    let elapsed = clock.measure { _ = SyntaxHighlighter.highlight(lines, .swift) }
    #expect(elapsed < .seconds(1))
}

@Test func languagesFromPathsAndFenceNames() {
    #expect(SyntaxLanguage.forPath("/a/b.swift") == .swift)
    #expect(SyntaxLanguage.forPath("/a/b.TSX") == .javascript)
    #expect(SyntaxLanguage.forPath("/a/Makefile") == .shell)
    #expect(SyntaxLanguage.forPath("/a/notes.txt") == .plain)
    #expect(SyntaxLanguage.named("typescript") == .javascript)
    #expect(SyntaxLanguage.named("bash title=x") == .shell)
    #expect(SyntaxLanguage.named(nil) == .plain)
    #expect(SyntaxLanguage.named("brainfuck") == .plain)
}
