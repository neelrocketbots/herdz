import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

@Test func chatLinkRoutes() {
    #expect(ChatLinkRoute(FileRef(path: "a.swift", line: 2).url) == .file(FileRef(path: "a.swift", line: 2)))
    #expect(ChatLinkRoute(URL(string: "https://herdr.dev")!) == .browser)
    #expect(ChatLinkRoute(URL(string: "http://localhost:3000")!) == .browser)
    #expect(ChatLinkRoute(URL(string: "javascript:alert(1)")!) == .ignore)
    #expect(ChatLinkRoute(URL(string: "tel:123")!) == .ignore)
}
