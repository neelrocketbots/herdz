import Testing
@testable import HerdzCore

@Test func minimumVersionIsSet() {
    #expect(HerdzCore.minimumHCVersion == "0.1.23")
}
