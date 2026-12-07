import Testing
import HerdieCore
@testable import Herdie

@Test func settingsStrings() {
    #expect(SettingsInfo.version("0.1.23") == "hc 0.1.23")
    #expect(SettingsInfo.version(nil) == "—")
    #expect(SettingsInfo.text("mac") == "mac")
    #expect(SettingsInfo.text(nil) == "—")
}

@Test func emptySpacesKind() {
    #expect(SpacesEmpty.kind(for: .connected) == .none)
    #expect(SpacesEmpty.kind(for: .connecting) == .connecting)
    #expect(SpacesEmpty.kind(for: nil) == .connecting)
    #expect(SpacesEmpty.kind(for: .reconnecting(attempt: 1, lastError: nil)) == .offline)
    #expect(SpacesEmpty.kind(for: .failed(.authRefused)) == .offline)
}
