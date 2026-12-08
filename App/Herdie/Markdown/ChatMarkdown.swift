import SwiftUI
import UIKit
import MarkdownUI
import HerdieCore

/// Opens a file reference in the preview. Set by the screen that can present it.
struct OpenFileAction: Sendable {
    let handler: @MainActor @Sendable (FileRef) -> Void
    @MainActor func callAsFunction(_ ref: FileRef) { handler(ref) }
}

extension EnvironmentValues {
    @Entry var openFile = OpenFileAction { _ in }
}

/// Chat and file markdown: the Glass theme, code colouring, file links to the preview, links through `herdieLinks()`.
struct ChatMarkdown: View, Equatable {
    let text: String
    var repo: GitHubRepo? = nil
    var selectable = true
    var codeTheme: TerminalTheme = .herdie
    /// Assistant text: a tap on an inline code span copies it.
    var copyCode = false

    /// Compared on text and repo, so `.equatable()` at the call site skips re-parsing when only other state changes.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.text == b.text && a.repo == b.repo && a.selectable == b.selectable && a.codeTheme == b.codeTheme && a.copyCode == b.copyCode }

    @ViewBuilder var body: some View {
        let linked = BreakableLinks.rewrite(GitHubShorthand.rewrite(MarkdownLinks.rewrite(text), repo: repo))
        let md = Markdown(copyCode ? InlineCodeCopy.rewrite(linked) : linked)
            .markdownTheme(.herdie(code: codeTheme))
            .markdownCodeSyntaxHighlighter(HerdieCodeHighlighter(theme: codeTheme))
            .markdownImageProvider(NoRemoteImages())
            .markdownInlineImageProvider(NoRemoteInlineImages())
        // Chat rows keep long press for Copy / Share / Select; the file preview selects in place.
        if selectable { md.textSelection(.enabled).modifier(CopyCodeLinks(enabled: copyCode)) } else { md.modifier(CopyCodeLinks(enabled: copyCode)) }
    }
}

/// Handles `herdie-copy:` links (inline code): copies the code, with a haptic and a brief "Copied". Other links
/// go on to whatever handler sits outside, as before.
private struct CopyCodeLinks: ViewModifier {
    let enabled: Bool
    @Environment(\.openURL) private var outer
    @State private var copies = 0
    @State private var shown = false

    @ViewBuilder func body(content: Content) -> some View {
        if enabled { copying(content) } else { content }
    }

    private func copying(_ content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard let code = InlineCodeCopy.code(from: url) else { outer(url); return .handled }
                UIPasteboard.general.string = code
                copies += 1
                return .handled
            })
            .overlay(alignment: .topTrailing) {
                if shown {
                    Label("Copied", systemImage: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.regularMaterial, in: .capsule)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .haptic(.success, trigger: copies)
            .task(id: copies) {
                guard copies > 0 else { return }
                AccessibilityNotification.Announcement("Copied").post()
                withAnimation(.easeOut(duration: 0.15)) { shown = true }
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { withAnimation(.easeIn(duration: 0.2)) { shown = false } }
            }
    }
}

/// Markdown images would fetch from the internet; Herdie talks only to the Mac. Show a placeholder.
struct NoRemoteImages: ImageProvider {
    func makeImage(url: URL?) -> some View {
        Label(url?.lastPathComponent ?? "Image", systemImage: "photo")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

struct NoRemoteInlineImages: InlineImageProvider {
    struct Skipped: Error {}
    func image(with url: URL, label: String) async throws -> Image { throw Skipped() }
}

struct HerdieCodeHighlighter: CodeSyntaxHighlighter {
    var theme: TerminalTheme = .herdie
    func highlightCode(_ code: String, language: String?) -> Text {
        let body = code.hasSuffix("\n") ? String(code.dropLast()) : code
        let lines = SyntaxHighlighter.highlight(body.components(separatedBy: "\n"), SyntaxLanguage.named(language))
        var out = AttributedString()
        for (i, line) in lines.enumerated() {
            if i > 0 { out += AttributedString("\n") }
            out += theme.attributed(line)
        }
        return Text(out)
    }
}

extension Theme {
    /// Glass look: system text colours, translucent code backgrounds, blue links. Works dark and light.
    @MainActor private static var built: [String: Theme] = [:]

    /// One built theme per terminal theme (building a MarkdownUI theme per row would add up).
    @MainActor static func herdie(code: TerminalTheme) -> Theme {
        if let t = built[code.id] { return t }
        let t = make(code: code)
        built[code.id] = t
        return t
    }

    @MainActor private static func make(code: TerminalTheme) -> Theme {
        Theme()
            .text { ForegroundColor(.primary) }
            .code { FontFamilyVariant(.monospaced); FontSize(.em(0.88)); ForegroundColor(.primary); BackgroundColor(Color.primary.opacity(0.09)) }
            .link { ForegroundColor(Color(rgb: 0x5AA2FF)) }
            .strong { FontWeight(.semibold) }
            .heading1 { c in c.label.accessibilityAddTraits(.isHeader).markdownMargin(top: .em(1), bottom: .em(0.5)).markdownTextStyle { FontWeight(.bold); FontSize(.em(1.4)) } }
            .heading2 { c in c.label.accessibilityAddTraits(.isHeader).markdownMargin(top: .em(0.875), bottom: .em(0.5)).markdownTextStyle { FontWeight(.bold); FontSize(.em(1.25)) } }
            .heading3 { c in c.label.accessibilityAddTraits(.isHeader).markdownMargin(top: .em(0.75), bottom: .em(0.375)).markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.1)) } }
            .paragraph { c in
                c.label.fixedSize(horizontal: false, vertical: true).relativeLineSpacing(.em(0.2)).markdownMargin(top: .zero, bottom: .em(0.625))
            }
            .codeBlock { c in
                ZStack(alignment: .topTrailing) {
                    ScrollView(.horizontal) {
                        c.label.fixedSize(horizontal: false, vertical: true)
                            .markdownTextStyle { FontFamilyVariant(.monospaced); FontSize(.em(0.82)); ForegroundColor(code.foregroundColor) }
                            .padding(12)
                    }
                    // The scroll area stops short of the copy button, so code never runs under it.
                    .padding(.trailing, 44)
                    // One element that reads the code itself; a bare label here would replace the code for VoiceOver.
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Code block")
                    CodeCopyButton(code: c.content, tint: code.lineNumberColor)
                }
                .background(code.backgroundColor, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
                .markdownMargin(top: .zero, bottom: .em(0.625))
            }
            .blockquote { c in
                HStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.24)).frame(width: 3)
                    c.label.markdownTextStyle { ForegroundColor(.secondary) }.padding(.leading, 10)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .table { c in
                c.label.fixedSize(horizontal: false, vertical: true)
                    .markdownTableBorderStyle(.init(color: Color.primary.opacity(0.16)))
                    .markdownMargin(top: .zero, bottom: .em(0.625))
            }
            .tableCell { c in
                c.label.markdownTextStyle { if c.row == 0 { FontWeight(.semibold) } }
                    .padding(.vertical, 4).padding(.horizontal, 8)
            }
            .listItem { c in c.label.markdownMargin(top: .em(0.2)) }
            .thematicBreak { Divider().overlay(Color.primary.opacity(0.16)).markdownMargin(top: .em(0.75), bottom: .em(0.75)) }
}
}
