import Testing
@testable import HerdieCore

@Test func minimumVersionIsSet() {
    #expect(HerdieCore.minimumHCVersion == "0.1.23")
}
