import SwiftUI
import UIKit
import HerdieCore

extension EnvironmentValues {
    /// The chat's GitHub origin, for `#123` and commit links. Nil when it has none.
    @Entry var githubRepo: GitHubRepo? = nil
}

/// Plain text with its links tappable: URLs and GitHub shorthand. Memoized per string, so scrolling doesn't re-detect.
struct LinkedText: View {
    let text: String
    @Environment(\.githubRepo) private var repo
    var body: some View { Text(LinkedTextCache.attributed(text, repo: repo)) }
}

@MainActor enum LinkedTextCache {
    private final class Box { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 300; return c }()

    static func attributed(_ text: String, repo: GitHubRepo?) -> AttributedString {
        guard text.utf8.count <= TranscriptParser.previewLimit else { return AttributedString(text) }
        let key = "\(repo.map { "\($0.owner)/\($0.name)" } ?? "")\u{0}\(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let a = PlainLinks.attributed(text, repo: repo)
        cache.setObject(Box(a), forKey: key)
        return a
    }
}

/// Routes every tapped link: files to the preview, web and system schemes to the system (which picks
/// GitHub, Linear, Mail... or Safari), other apps' schemes after a confirmation.
struct HerdieLinks: ViewModifier {
    /// Passed in, not read from the environment: a modifier sees the environment outside its own position,
    /// and the `\.openFile` value is set just before it is applied.
    let openFile: OpenFileAction
    @State private var pending: URL?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                Self.handle(url, openFile: { openFile($0) }, open: open, confirm: { pending = $0 }) ? .handled : .discarded
            })
            .confirmationDialog(pending.map(LinkRoute.confirmTitle) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { url in
                Button("Open") { open(url) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Can't open link", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    /// The routing for a tapped link, with the three outcomes as closures so it can be tested.
    @MainActor static func handle(_ url: URL, openFile: (FileRef) -> Void, open: (URL) -> Void, confirm: (URL) -> Void) -> Bool {
        switch LinkRoute(url) {
        case .file(let ref): openFile(ref)
        case .open(let url): open(url)
        case .confirm(let url): confirm(url)
        case .ignore: return false
        }
        return true
    }

    private func open(_ url: URL) {
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok { Task { @MainActor in failed = true } }
        }
    }
}

extension View {
    func herdieLinks(openFile: OpenFileAction) -> some View { modifier(HerdieLinks(openFile: openFile)) }
}
