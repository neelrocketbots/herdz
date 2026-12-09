import Foundation
import Testing
@testable import HerdieCore

private func link(_ code: String, shown: String? = nil) -> String {
    "[\(shown ?? "`\(code)`")](\(InlineCodeCopy.url(for: code).absoluteString))"
}

@Test func inlineCodeBecomesCopyLink() {
    #expect(InlineCodeCopy.rewrite("Run `cat rev-out.txt` now") == "Run \(link("cat rev-out.txt")) now")
}

@Test func copyURLRoundTripsAnyText() {
    for s in ["a b", "x)y(z", "100% sure", "é ☃ `tick`", "a\\b", "<>[]"] {
        #expect(InlineCodeCopy.code(from: InlineCodeCopy.url(for: s)) == s)
    }
    #expect(InlineCodeCopy.code(from: URL(string: "https://x.dev")!) == nil)
    #expect(InlineCodeCopy.url(for: "a b").absoluteString.contains(" ") == false)
}

@Test func backtickRunsOfAnyLength() {
    #expect(InlineCodeCopy.rewrite("a ``x`y`` b") == "a \(link("x`y", shown: "``x`y``")) b")
    #expect(InlineCodeCopy.rewrite("```x``` b") == "```x``` b".replacingOccurrences(of: "```x```", with: link("x", shown: "```x```")))
}

@Test func spaceStrippingFollowsCommonMark() {
    #expect(InlineCodeCopy.rewrite("`` `x` ``") == link("`x`", shown: "`` `x` ``"))
    #expect(InlineCodeCopy.rewrite("`  a  `") == link(" a ", shown: "`  a  `"))
}

@Test func unmatchedBackticksStayLiteral() {
    #expect(InlineCodeCopy.rewrite("a ` b") == "a ` b")
    #expect(InlineCodeCopy.rewrite("``a` b") == "``a` b")
}

@Test func escapedBackticksAreNotCode() {
    #expect(InlineCodeCopy.rewrite(#"a \`b\` c"#) == #"a \`b\` c"#)
    #expect(InlineCodeCopy.rewrite(#"\`a `b`"#) == "\\`a \(link("b"))")
    // A backslash inside code is literal, so it doesn't escape the closing tick.
    #expect(InlineCodeCopy.rewrite(#"`a\`"#) == "\(link(#"a\"#, shown: #"`a\`"#))")
}

@Test func codeInsideLinkTextIsUnwrappedSoTheLinkKeepsItsTint() {
    #expect(InlineCodeCopy.rewrite("see [`x`](https://example.com/a)") == "see [x](https://example.com/a)")
    #expect(InlineCodeCopy.rewrite("[a `y` b](https://e.com)") == "[a y b](https://e.com)")
    // Text that would read as markdown is escaped, so the shown text is the same.
    #expect(InlineCodeCopy.rewrite("[`a*b_c`](https://e.com)") == "[a\\*b\\_c](https://e.com)")
}

@Test func imageAltCodeIsLeftAlone() {
    let img = "![`alt`](a.png)"
    #expect(InlineCodeCopy.rewrite(img) == img)
}

@Test func fileLinksFromMarkdownLinksStayLinks() {
    let s = MarkdownLinks.rewrite("open `App/Chat.swift:42` and `ls`")
    let out = InlineCodeCopy.rewrite(s)
    #expect(out.contains("[App/Chat.swift:42](herdie-file:"))
    #expect(out.contains(link("ls")))
}

@Test func bracketsOutsideLinksDoNotHideCode() {
    #expect(InlineCodeCopy.rewrite("a[0 and `x`") == "a[0 and \(link("x"))")
    #expect(InlineCodeCopy.rewrite("[x] `y`") == "[x] \(link("y"))")
    #expect(InlineCodeCopy.rewrite(#"\[`x`"#) == "\\[\(link("x"))")
}

@Test func linkDestinationsAreNotTouched() {
    let s = "[a](https://e.com/`x`) `y`"
    #expect(InlineCodeCopy.rewrite(s) == "[a](https://e.com/`x`) \(link("y"))")
}

@Test func fencedBlocksAreUnchanged() {
    let s = "`a`\n```sh\necho `b`\n```\n`c`"
    #expect(InlineCodeCopy.rewrite(s) == "\(link("a"))\n```sh\necho `b`\n```\n\(link("c"))")
    let tilde = "~~~\n`b`\n~~~"
    #expect(InlineCodeCopy.rewrite(tilde) == tilde)
    // An unclosed fence runs to the end.
    #expect(InlineCodeCopy.rewrite("```\n`b`") == "```\n`b`")
    // A longer fence is not closed by a shorter run.
    #expect(InlineCodeCopy.rewrite("````\n```\n`b`\n````") == "````\n```\n`b`\n````")
}

@Test func indentedCodeBlocksAreUnchanged() {
    let s = "para\n\n    `literal`\n    more `x`\n\nafter `y`"
    #expect(InlineCodeCopy.rewrite(s) == "para\n\n    `literal`\n    more `x`\n\nafter \(link("y"))")
    #expect(InlineCodeCopy.rewrite("\t`t`") == "\t`t`")
}

@Test func indentedLinesInListsAreStillText() {
    let s = "- item\n\n    continues `x`"
    #expect(InlineCodeCopy.rewrite(s) == "- item\n\n    continues \(link("x"))")
    #expect(InlineCodeCopy.rewrite("  - nested `x`") == "  - nested \(link("x"))")
    // An indented line right after a paragraph line is a continuation, not code.
    #expect(InlineCodeCopy.rewrite("text\n    `x`") == "text\n    \(link("x"))")
}

@Test func emptyAndBlankCodeAreSkipped() {
    #expect(InlineCodeCopy.rewrite("a ` ` b") == "a ` ` b")
    #expect(InlineCodeCopy.rewrite("no code here") == "no code here")
}

@Test func severalSpansOnOneLine() {
    #expect(InlineCodeCopy.rewrite("`a` and `b`") == "\(link("a")) and \(link("b"))")
}

@Test func fencesInsideListItemsAreUnchanged() {
    let s = "- step\n\n    ```sh\n    echo `x`\n    ```\n\n    after `y`"
    #expect(InlineCodeCopy.rewrite(s) == "- step\n\n    ```sh\n    echo `x`\n    ```\n\n    after \(link("y"))")
    let marker = "1. run:\n   ```\n   `x`\n   ```\n   `y`"
    #expect(InlineCodeCopy.rewrite(marker) == "1. run:\n   ```\n   `x`\n   ```\n   \(link("y"))")
    let same = "- ```sh\n  `x`\n  ```"
    #expect(InlineCodeCopy.rewrite(same) == same)
}

@Test func fencesInsideBlockquotesAreUnchanged() {
    let s = "> ```sh\n> echo `x`\n> ```\n> then `y`"
    #expect(InlineCodeCopy.rewrite(s) == "> ```sh\n> echo `x`\n> ```\n> then \(link("y"))")
    let nested = "> - a\n>\n>     ```\n>     `x`\n>     ```"
    #expect(InlineCodeCopy.rewrite(nested) == nested)
}
