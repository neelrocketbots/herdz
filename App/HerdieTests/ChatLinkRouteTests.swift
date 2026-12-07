import Foundation
import SwiftUI
import Testing
@testable import Herdie
@testable import HerdieCore

@Test @MainActor func linkedTextCacheLinksAndMemoizes() {
    let repo = GitHubRepo(owner: "me", name: "herdie")
    let a = LinkedTextCache.attributed("see https://herdr.dev and #5", repo: repo)
    #expect(a.runs.filter { $0.link != nil }.map(\.link) == [URL(string: "https://herdr.dev")!, URL(string: "https://github.com/me/herdie/issues/5")!])
    #expect(LinkedTextCache.attributed("see https://herdr.dev and #5", repo: repo) == a)
    #expect(LinkedTextCache.attributed("see #5", repo: nil).runs.allSatisfy { $0.link == nil })
}

@Test @MainActor func herdieLinksRouteToTheGivenActions() {
    var file: FileRef?, opened: URL?, asked: URL?
    func go(_ s: String) -> Bool {
        HerdieLinks.handle(URL(string: s)!, openFile: { file = $0 }, open: { opened = $0 }, confirm: { asked = $0 })
    }
    #expect(go(FileRef(path: "Sources/Chat.swift", line: 40).url.absoluteString))
    #expect(file == FileRef(path: "Sources/Chat.swift", line: 40))
    #expect(go("https://herdr.dev")  && opened == URL(string: "https://herdr.dev"))
    #expect(go("slack://open")  && asked == URL(string: "slack://open"))
    #expect(!go("javascript:alert(1)"))
}
