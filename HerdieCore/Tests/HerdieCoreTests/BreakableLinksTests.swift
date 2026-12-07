import Foundation
import Testing
@testable import HerdieCore

private let z = "\u{200B}"

@Test func breakableInsertsAfterSeparators() {
    #expect(BreakableLinks.breakable("short/url") == "short/url")
    #expect(BreakableLinks.breakable("has a space in it, quite long") == "has a space in it, quite long")
    let s = BreakableLinks.breakable("https://github.com/a/b")
    #expect(s == "https://\(z)github.\(z)com/\(z)a/\(z)b")
    #expect(s.replacingOccurrences(of: z, with: "") == "https://github.com/a/b")
    // No break chance at the very end.
    #expect(!BreakableLinks.breakable("https://example.com/path/").hasSuffix(z))
}

@Test func rewriteBareURLBecomesLinkWithSameTarget() {
    let out = BreakableLinks.rewrite("See https://github.com/owner/repo/pull/12.")
    #expect(out.hasPrefix("See ["))
    #expect(out.hasSuffix("](<https://github.com/owner/repo/pull/12>)."))
    #expect(out.contains(z))
}

@Test func rewriteLongLinkTextOnly() {
    let out = BreakableLinks.rewrite("[App/Herdie/Chat/ChatView.swift](herdie-file:App/Herdie/Chat/ChatView.swift)")
    #expect(out.contains("](herdie-file:App/Herdie/Chat/ChatView.swift)"))
    #expect(out.contains("Chat/\(z)ChatView"))
    #expect(BreakableLinks.rewrite("[#12](https://github.com/o/r/issues/12)") == "[#12](https://github.com/o/r/issues/12)")
}

@Test func rewriteLeavesCodeAlone() {
    let fenced = "```\nhttps://github.com/owner/repo/pull/12\n```"
    #expect(BreakableLinks.rewrite(fenced) == fenced)
    let span = "run `curl https://example.com/some/long/path` now"
    #expect(BreakableLinks.rewrite(span) == span)
    let auto = "<https://example.com/some/long/path>"
    #expect(BreakableLinks.rewrite(auto) == auto)
}

@Test func rewriteEscapesMarkdownInShownText() {
    let out = BreakableLinks.rewrite("go https://example.com/a_b_c/*x*/long")
    #expect(out.contains("a\\_\(z)b\\_\(z)c"))
    #expect(out.contains("](<https://example.com/a_b_c/*x*/long>)"))
}

@Test func plainLinksAreBreakableButKeepURL() {
    let a = PlainLinks.attributed("open https://github.com/owner/repo/pull/12 now", repo: nil)
    let runs = a.runs.compactMap { $0.link == nil ? nil : (String(a[$0.range].characters), $0.link!) }
    #expect(runs.count == 1)
    #expect(runs[0].1.absoluteString == "https://github.com/owner/repo/pull/12")
    #expect(runs[0].0.contains(z))
    #expect(String(a.characters).replacingOccurrences(of: z, with: "") == "open https://github.com/owner/repo/pull/12 now")
}

@Test func parenthesisedURLKeepsItsClosingParen() {
    let wiki = BreakableLinks.rewrite("Read https://en.wikipedia.org/wiki/Foo_(bar) ok")
    #expect(wiki.contains("](<https://en.wikipedia.org/wiki/Foo_(bar)>) ok"))
    let wrapped = BreakableLinks.rewrite("(see https://x.com/a/b/c/d/e)")
    #expect(wrapped.hasPrefix("(see ["))
    #expect(wrapped.hasSuffix("](<https://x.com/a/b/c/d/e>))"))
}

@Test func codeSpansNeverGetZeroWidthSpaces() {
    let linked = "[`App/Herdie/Chat/ChatView.swift:42`](herdie-file:App/Herdie/Chat/ChatView.swift)"
    #expect(BreakableLinks.rewrite(linked) == linked)
    let span = "see `App/Herdie/Chat/ChatView.swift:42` and `[a long link text here](https://example.com/x)`"
    #expect(!BreakableLinks.rewrite(span).contains(z))
    // Prose link text and bare URLs still wrap.
    #expect(BreakableLinks.rewrite("[App/Herdie/Chat/ChatView.swift](herdie-file:x)").contains(z))
    #expect(BreakableLinks.rewrite("go https://github.com/owner/repo/pull/12").contains(z))
}
