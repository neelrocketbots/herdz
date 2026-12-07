import Foundation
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
